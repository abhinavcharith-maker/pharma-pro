import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:intl/intl.dart';

import '../../core/database/app_database.dart';
import '../../core/data/medicine_catalogue.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/services/hsn_search_service.dart';
import 'widgets/find_medicines_tab_view.dart';
import 'widgets/batch_assignment_sheet.dart';
import 'widgets/medicine_history_tab_view.dart';

class StockManagementScreen extends ConsumerStatefulWidget {
  const StockManagementScreen({super.key});

  @override
  ConsumerState<StockManagementScreen> createState() =>
      _StockManagementScreenState();
}

class _StockManagementScreenState extends ConsumerState<StockManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounceTimer;
  List<MedicineWithStock>? _cachedStorageMedicines;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    final initialQuery = ref.read(inventorySearchQueryProvider);
    if (initialQuery.isNotEmpty) {
      _searchController.text = initialQuery;
    }
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _showAddMedicineSheet(
    BuildContext context, {
    String? initialName,
    String? initialStrength,
    String? initialCompany,
    int? initialUnitsPerSheet,
    String? initialSoldAs,
    double? initialMinThreshold,
    String? initialHsnCode,
    double? initialGstPercentage,
    bool? initialIsPrescriptionRequired,
  }) async {
    final newMedId = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 250),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      ),
      builder: (ctx) => AddMedicineModalSheet(
        initialName: initialName,
        initialStrength: initialStrength,
        initialCompany: initialCompany,
        initialUnitsPerSheet: initialUnitsPerSheet,
        initialSoldAs: initialSoldAs,
        initialMinThreshold: initialMinThreshold,
        initialHsnCode: initialHsnCode,
        initialGstPercentage: initialGstPercentage,
        initialIsPrescriptionRequired: initialIsPrescriptionRequired,
      ),
    );

    if (newMedId != null && context.mounted) {
      final db = ref.read(databaseProvider);
      final item = await db.getMedicineWithStockById(newMedId);
      if (item != null && context.mounted) {
        _showAddQuantitySheet(context, item);
      }
    }
  }

  void _showEditMedicineSheet(BuildContext context, MedicineWithStock item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 250),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      ),
      builder: (ctx) => _EditMedicineModalSheet(item: item),
    );
  }

  void _showAddQuantitySheet(BuildContext context, MedicineWithStock item) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (ctx) => _AddQuantityModalSheet(item: item),
    );
  }

  void _showSubtractQuantitySheet(
    BuildContext context,
    MedicineWithStock item,
  ) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (ctx) => _SubtractQuantityModalSheet(item: item),
    );
  }

  void _showDeleteConfirmation(BuildContext context, MedicineWithStock item) {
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
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delete Medicine Profile?',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to permanently delete "${item.medicine.name}" from the medicine storage?',
              style: GoogleFonts.inter(fontSize: 14),
            ),
            const SizedBox(height: 8),
            Text(
              'This is a destructive operation. The medicine profile and its active batches (${item.batches.length}) will be removed from inventory. Historical sales and invoices will remain safely preserved for reporting integrity.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final db = ref.read(databaseProvider);
              await db.deleteMedicine(item.medicine.id);
              HapticFeedback.heavyImpact();
              if (context.mounted) {
                await showOperationSuccessDialog(
                  context: context,
                  title: 'Medicine Profile Deleted',
                  subtitle:
                      '${item.medicine.name} was deleted from storage.',
                  isDestructive: true,
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete Profile'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(primaryNavIndexProvider, (prev, next) {
      if (next == 2 && prev != 2) {
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        }
      }
    });

    ref.listen<int>(stockManagementResetTriggerProvider, (prev, next) {
      if (next > 0) {
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        }
        _searchController.clear();
        _searchDebounceTimer?.cancel();
        if (mounted) {
          setState(() {
            _cachedStorageMedicines = null;
          });
        }
      }
    });

    ref.listen<String>(inventorySearchQueryProvider, (prev, next) {
      if (next.isEmpty && _searchController.text.isNotEmpty) {
        _searchController.clear();
      }
      ref.read(storageSearchPageProvider.notifier).state = 0;
    });

    final filterCat = ref.watch(inventoryFilterCategoryProvider);
    final searchQ = ref.watch(inventorySearchQueryProvider);
    final storageMedicinesAsync = ref.watch(storageMedicinesStreamProvider);

    return Scaffold(
      resizeToAvoidBottomInset: false,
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
          'Stock Management',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        actions: [
          if (_tabController.index == 0)
            Container(
              margin: const EdgeInsets.only(right: 12),
              child: ElevatedButton.icon(
                onPressed: () => _showAddMedicineSheet(context),
                icon: const Icon(
                  LucideIcons.plus,
                  size: 16,
                  color: Colors.white,
                ),
                label: Text(
                  'Add Medicine',
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.2),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: false,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: 0.7),
          indicatorColor: AppColors.cyanVibrant,
          indicatorWeight: 3,
          indicatorSize: TabBarIndicatorSize.tab,
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          labelStyle: GoogleFonts.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: GoogleFonts.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
          tabs: const [
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Medicine Storage'),
              ),
            ),
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Find Medicines'),
              ),
            ),
            Tab(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Medicine History'),
              ),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        physics: const ClampingScrollPhysics(),
        children: [
          // -----------------------------------------------------------
          // TAB 1: MEDICINE STORAGE (RECENT 10 / FULL STORAGE MODE §6)
          // -----------------------------------------------------------
          Column(
            children: [
              // Search Input Field with 150ms debounce
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: SearchInputField(
                  controller: _searchController,
                  hintText: 'Search storage by name, strength, company...',
                  onChanged: (val) {
                    _searchDebounceTimer?.cancel();
                    _searchDebounceTimer = Timer(
                      const Duration(milliseconds: 150),
                      () {
                        if (mounted) {
                          ref.read(storageSearchPageProvider.notifier).state =
                              0;
                          ref
                              .read(inventorySearchQueryProvider.notifier)
                              .state = val
                              .trim()
                              .toLowerCase();
                        }
                      },
                    );
                  },
                ),
              ),

              // Filter Chips Row
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    _buildFilterChip(
                      'All Items',
                      InventoryFilterCategory.all,
                      filterCat,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      'In Stock',
                      InventoryFilterCategory.inStock,
                      filterCat,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      'Low Stock',
                      InventoryFilterCategory.lowStock,
                      filterCat,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      'Out of Stock',
                      InventoryFilterCategory.outOfStock,
                      filterCat,
                    ),
                  ],
                ),
              ),

              // Storage List Header (§5: Technical database limit text completely removed)
              Consumer(
                builder: (context, ref, _) {
                  final isFull = ref.watch(isFullStorageModeProvider);
                  final page = ref.watch(storagePageProvider);
                  final searchPage = ref.watch(storageSearchPageProvider);
                  if (searchQ.isEmpty && !isFull)
                    return const SizedBox.shrink();

                  final countsAsync = ref.watch(
                    storageSectionCountsStreamProvider,
                  );
                  final totalMatches = countsAsync.value != null
                      ? (countsAsync.value!.yourStockCount +
                            countsAsync.value!.addToStockCount)
                      : 0;
                  final totalSearchPages = (totalMatches / 50).ceil();

                  return Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          searchQ.isNotEmpty
                              ? (totalSearchPages > 1
                                    ? 'Search Results • Page ${searchPage + 1} of $totalSearchPages ($totalMatches matches)'
                                    : 'Search Results ($totalMatches matches)')
                              : 'Full Storage Mode • Page ${page + 1}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (isFull && searchQ.isEmpty)
                          InkWell(
                            onTap: () {
                              ref
                                      .read(isFullStorageModeProvider.notifier)
                                      .state =
                                  false;
                              ref.read(storagePageProvider.notifier).state = 0;
                            },
                            child: Text(
                              'Exit Full Storage',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),

              // Medicine Storage List (Smooth Animated Transition §5, §6)
              Expanded(
                child: storageMedicinesAsync.when(
                  data: (medList) {
                    _cachedStorageMedicines = medList;
                    return _buildStorageAnimatedList(
                      medList: medList,
                      searchQ: searchQ,
                      filterCat: filterCat,
                      isBackgroundLoading: false,
                    );
                  },
                  loading: () {
                    if (_cachedStorageMedicines != null) {
                      return _buildStorageAnimatedList(
                        medList: _cachedStorageMedicines!,
                        searchQ: searchQ,
                        filterCat: filterCat,
                        isBackgroundLoading: true,
                      );
                    }
                    return const Center(child: CircularProgressIndicator());
                  },
                  error: (err, _) {
                    if (_cachedStorageMedicines != null &&
                        _cachedStorageMedicines!.isNotEmpty) {
                      return _buildStorageAnimatedList(
                        medList: _cachedStorageMedicines!,
                        searchQ: searchQ,
                        filterCat: filterCat,
                        isBackgroundLoading: false,
                      );
                    }
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 40,
                              color: AppColors.error,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Unable to load medicine storage',
                              style: GoogleFonts.inter(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$err',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              onPressed: () {
                                ref.invalidate(storageMedicinesStreamProvider);
                                ref.invalidate(
                                  storageSectionCountsStreamProvider,
                                );
                              },
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Retry'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),

          // -----------------------------------------------------------
          // TAB 3: FIND MEDICINES (1,100+ CATALOGUE §3, §4, §5, §6)
          // -----------------------------------------------------------
          FindMedicinesTabView(
            onAddMedicine: (med) {
              _showAddMedicineSheet(
                context,
                initialName: med.displayName,
                initialUnitsPerSheet: med.unitsPerSheet,
                initialSoldAs:
                    (med.dosageForm == 'Syrup' ||
                        med.dosageForm == 'Drops' ||
                        med.dosageForm == 'Ointment' ||
                        med.dosageForm == 'Gel' ||
                        med.dosageForm == 'Liquid' ||
                        med.dosageForm == 'Spray' ||
                        med.dosageForm == 'Paste' ||
                        med.dosageForm == 'Injection')
                    ? 'units'
                    : 'sheets',
                initialMinThreshold: med.defaultMinStockThreshold,
                initialHsnCode: med.hsnCode,
                initialGstPercentage: med.gstPercentage,
                initialIsPrescriptionRequired: med.isPrescriptionRequired,
              );
            },
          ),

          // -----------------------------------------------------------
          // TAB 3: MEDICINE HISTORY (§14)
          // -----------------------------------------------------------
          const MedicineHistoryTabView(),
        ],
      ),
      floatingActionButton: null,
    );
  }

  Widget _buildStorageAnimatedList({
    required List<MedicineWithStock> medList,
    required String searchQ,
    required InventoryFilterCategory filterCat,
    required bool isBackgroundLoading,
  }) {
    final isFull = ref.watch(isFullStorageModeProvider);
    final page = ref.watch(storagePageProvider);
    final searchPage = ref.watch(storageSearchPageProvider);

    final countsAsync = ref.watch(storageSectionCountsStreamProvider);
    final counts =
        countsAsync.value ??
        (
          yourStockCount: medList.where((m) => m.isStoreInventory).length,
          addToStockCount: medList.where((m) => !m.isStoreInventory).length,
        );

    final yourStock = medList.where((m) => m.isStoreInventory).toList();

    final List<_StorageListItem> items = [];

    final showYourStockHeader =
        yourStock.isNotEmpty ||
        (searchQ.isEmpty && !isFull && counts.yourStockCount > 0);

    if (showYourStockHeader) {
      items.add(
        _StorageHeaderItem(
          key: const Key('header_your_stock'),
          title: 'YOUR STOCK',
          subtitle: 'Medicines added to your store inventory',
          count: counts.yourStockCount,
          icon: LucideIcons.packageCheck,
          iconColor: const Color(0xFF16A34A),
          iconBgColor: const Color(0xFFDCFCE7),
          backgroundColor: const Color(0xFFF0FDF4),
          borderColor: const Color(0xFFBBF7D0),
          titleColor: const Color(0xFF15803D),
          subtitleColor: const Color(0xFF166534).withValues(alpha: 0.85),
          badgeBgColor: const Color(0xFFDCFCE7),
          badgeBorderColor: const Color(0xFF86EFAC),
          badgeTextColor: const Color(0xFF15803D),
          isFirst: true,
        ),
      );
      for (final med in yourStock) {
        items.add(_StorageMedicineItem(med));
      }
    }

    final showFooter = searchQ.isEmpty || counts.yourStockCount > 50;

    if (showFooter && items.isNotEmpty) {
      items.add(const _StorageFooterItem());
    }

    return AnimatedSwitcher(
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
      child: yourStock.isEmpty
          ? EmptyStateView(
              key: ValueKey('empty_storage_${filterCat.name}_$searchQ'),
              icon: LucideIcons.packageX,
              title: searchQ.isNotEmpty
                  ? 'No Matching Medicines'
                  : 'Storage Empty',
              description: searchQ.isNotEmpty
                  ? 'No stocked medicine found in storage for "$searchQ".'
                  : 'No medicines in your inventory yet. Tap Add Medicine or browse Find Medicine to add to stock.',
              actionLabel: 'Add Medicine',
              onAction: () => _showAddMedicineSheet(context),
            )
          : Column(
              key: ValueKey(
                'storage_list_${filterCat.name}_${searchQ.isEmpty ? "all" : searchQ}',
              ),
              children: [
                if (isBackgroundLoading)
                  const SizedBox(
                    height: 2,
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: AppColors.primary,
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 80),
                    physics: const ClampingScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final entry = items[index];

                      if (entry is _StorageHeaderItem) {
                        return _buildStorageSectionHeader(
                          key: entry.key,
                          title: entry.title,
                          subtitle: entry.subtitle,
                          count: entry.count,
                          icon: entry.icon,
                          iconColor: entry.iconColor,
                          iconBgColor: entry.iconBgColor,
                          backgroundColor: entry.backgroundColor,
                          borderColor: entry.borderColor,
                          titleColor: entry.titleColor,
                          subtitleColor: entry.subtitleColor,
                          badgeBgColor: entry.badgeBgColor,
                          badgeBorderColor: entry.badgeBorderColor,
                          badgeTextColor: entry.badgeTextColor,
                          isFirst: entry.isFirst,
                        );
                      } else if (entry is _StorageMedicineItem) {
                        final item = entry.item;
                        return RepaintBoundary(
                          key: ValueKey(item.medicine.id),
                          child: _buildStorageCard(item),
                        );
                      } else if (entry is _StorageFooterItem) {
                        if (searchQ.isNotEmpty) {
                          final totalSearchCount =
                              counts.yourStockCount + counts.addToStockCount;
                          final totalSearchPages = (totalSearchCount / 50)
                              .ceil();
                          if (totalSearchPages <= 1) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 24),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    if (searchPage > 0)
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.lightImpact();
                                            ref
                                                    .read(
                                                      storageSearchPageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                searchPage - 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronLeft,
                                            size: 16,
                                          ),
                                          label: Text('Page $searchPage'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (searchPage > 0 &&
                                        (searchPage + 1) < totalSearchPages)
                                      const SizedBox(width: 10),
                                    if ((searchPage + 1) < totalSearchPages)
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.mediumImpact();
                                            ref
                                                    .read(
                                                      storageSearchPageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                searchPage + 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronRight,
                                            size: 16,
                                          ),
                                          label: Text(
                                            'Next (Page ${searchPage + 2})',
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.primary,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Showing ${(searchPage * 50) + 1} - ${(searchPage * 50) + medList.length} of $totalSearchCount matching results',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          );
                        } else if (!isFull) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 24),
                            child: TactileCard(
                              onTap: () {
                                HapticFeedback.mediumImpact();
                                ref
                                        .read(
                                          isFullStorageModeProvider.notifier,
                                        )
                                        .state =
                                    true;
                                ref.read(storagePageProvider.notifier).state =
                                    0;
                              },
                              color: AppColors.primarySoft,
                              padding: const EdgeInsets.symmetric(
                                vertical: 14,
                                horizontal: 16,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      LucideIcons.database,
                                      size: 18,
                                      color: AppColors.primaryDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'View Full Storage',
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        } else {
                          return Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 24),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    if (page > 0)
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.lightImpact();
                                            ref
                                                    .read(
                                                      storagePageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                page - 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronLeft,
                                            size: 16,
                                          ),
                                          label: Text('Page $page'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (page > 0 && medList.length >= 100)
                                      const SizedBox(width: 10),
                                    if (medList.length >= 100)
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.mediumImpact();
                                            ref
                                                    .read(
                                                      storagePageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                page + 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronRight,
                                            size: 16,
                                          ),
                                          label: const Text('Next (+100)'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.primary,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                TextButton.icon(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    ref
                                            .read(
                                              isFullStorageModeProvider
                                                  .notifier,
                                            )
                                            .state =
                                        false;
                                    ref
                                            .read(storagePageProvider.notifier)
                                            .state =
                                        0;
                                  },
                                  icon: const Icon(
                                    LucideIcons.logOut,
                                    size: 15,
                                    color: AppColors.textSecondary,
                                  ),
                                  label: Text(
                                    'Exit Full Storage',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                      }

                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildStorageSectionHeader({
    required Key key,
    required String title,
    required String subtitle,
    required int count,
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required Color backgroundColor,
    required Color borderColor,
    required Color titleColor,
    required Color subtitleColor,
    required Color badgeBgColor,
    required Color badgeBorderColor,
    required Color badgeTextColor,
    bool isFirst = false,
  }) {
    return Padding(
      key: key,
      padding: EdgeInsets.fromLTRB(2, isFirst ? 4 : 18, 2, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: iconBgColor,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(icon, size: 14, color: iconColor),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.outfit(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                          color: titleColor,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBgColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: badgeBorderColor),
                        ),
                        child: Text(
                          '$count',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: badgeTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: subtitleColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(
    String label,
    InventoryFilterCategory category,
    InventoryFilterCategory current,
  ) {
    final isSelected = category == current;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        HapticFeedback.selectionClick();
        ref.read(highlightedMedicineIdProvider.notifier).state = null;
        ref.read(storagePageProvider.notifier).state = 0;
        ref.read(storageSearchPageProvider.notifier).state = 0;
        if (_searchController.text.isNotEmpty) {
          _searchController.clear();
          ref.read(inventorySearchQueryProvider.notifier).state = '';
        }
        ref.read(inventoryFilterCategoryProvider.notifier).state = category;
      },
      selectedColor: AppColors.primary,
      backgroundColor: AppColors.surface,
      labelStyle: GoogleFonts.inter(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: isSelected ? Colors.white : AppColors.textSecondary,
      ),
      side: BorderSide(
        color: isSelected ? AppColors.primary : AppColors.border,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
    );
  }

  // -------------------------------------------------------------
  // MEDICINE STORAGE CARD (§8: EDIT MEDICINE, ADD QUANTITY, DELETE)
  // (NO "Add Batch" button on profile card §7)
  // -------------------------------------------------------------

  Widget _buildStorageCard(MedicineWithStock item) {
    final med = item.medicine;
    final isSheets = med.soldAs == 'sheets';
    final isOut = item.totalStock <= 0;
    final isLow = item.isLowStock;
    final highlightedMedId = ref.watch(highlightedMedicineIdProvider);
    final isHighlighted = highlightedMedId == med.id;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TactileCard(
        padding: const EdgeInsets.all(16),
        color: isHighlighted
            ? AppColors.primarySoft.withValues(alpha: 0.5)
            : null,
        border: isHighlighted
            ? Border.all(color: AppColors.primary, width: 2.2)
            : null,
        shadows: isHighlighted
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.18),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isHighlighted) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.checkCircle2,
                      size: 12,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Selected Medicine',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Row 1: Name, Strength, Placement
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: med.isPrescriptionRequired
                                  ? const Color(0xFFE53935)
                                  : const Color(0xFF43A047),
                              shape: BoxShape.circle,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              med.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            key: ValueKey('edit_identity_${med.id}'),
                            onTap: () =>
                                _showEditMedicineIdentityDialog(context, item),
                            borderRadius: BorderRadius.circular(12),
                            child: const Padding(
                              padding: EdgeInsets.all(4.0),
                              child: Icon(
                                LucideIcons.edit2,
                                size: 12.5,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: PlacementChip(
                    placement: med.placement,
                    medicineName: med.name,
                    onSavePlacement: (newPlacement) async {
                      final db = ref.read(databaseProvider);
                      await db.updateMedicinePlacement(med.id, newPlacement);
                      if (!mounted) return;
                      showGreenSuccessSnackBar(
                        context,
                        'Medicine placement updated',
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Row 2: Stock Information UI — Total Quantity, Units Per Sheet, Selling Price (§13, §14)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. LEFT: Total Quantity
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total Quantity',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${item.totalStock.toInt()} units',
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: isOut
                                ? AppColors.outOfStock
                                : (isLow
                                      ? AppColors.lowStock
                                      : AppColors.primaryDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // 2. CENTER: Units / Sheet or Single Item (Simplified display and Quick Edit §4, §5)
                Expanded(
                  child: InkWell(
                    onTap: isSheets
                        ? () => _showQuickEditUnitsPerSheet(context, item)
                        : null,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  isSheets ? 'Units/Sheet' : 'Single Item',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isSheets) ...[
                                const SizedBox(width: 3),
                                const Icon(
                                  LucideIcons.edit2,
                                  size: 10,
                                  color: AppColors.textMuted,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              (isSheets && med.unitsPerSheet > 0)
                                  ? '${med.unitsPerSheet} units/sheet'
                                  : '—',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: (isSheets && med.unitsPerSheet > 0)
                                    ? AppColors.primaryDark
                                    : AppColors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // 3. RIGHT: Selling Price (Quick Edit §6, Dual Price Preference §12-13)
                Expanded(
                  child: InkWell(
                    key: ValueKey('edit_price_${med.id}'),
                    onTap: () => _showQuickEditSellingPrice(context, item),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                LucideIcons.edit2,
                                size: 10,
                                color: AppColors.textMuted,
                              ),
                              const SizedBox(width: 3),
                              Flexible(
                                child: Text(
                                  'Selling Price',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              (ref.watch(
                                            medicinePriceDisplayProvider,
                                          )[med.id] ==
                                          'sheets' &&
                                      med.soldAs == 'sheets' &&
                                      med.unitsPerSheet > 0)
                                  ? '₹${(med.sellingPrice * med.unitsPerSheet).toStringAsFixed(2)} / sheet'
                                  : '₹${med.sellingPrice.toStringAsFixed(2)} / unit',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.success,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),

            // Row 3: PRIMARY PROFILE ACTIONS (§8: EDIT MEDICINE, ADD QUANTITY, DELETE)
            // (NO "Add Batch" here §7)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // 1. Edit Medicine Action (§8.1)
                  OutlinedButton.icon(
                    onPressed: () => _showEditMedicineSheet(context, item),
                    icon: const Icon(LucideIcons.edit2, size: 14),
                    label: const Text('Edit'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryDark,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // 1.5 Batches Action
                  OutlinedButton.icon(
                    key: ValueKey('btn_batches_${med.id}'),
                    onPressed: () => showBatchAssignmentSheet(
                      context: context,
                      medicine: med,
                    ),
                    icon: const Icon(LucideIcons.boxes, size: 14),
                    label: const Text('Batches'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryDark,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // 2. Add Quantity Action (§8.1 & §10)
                  ElevatedButton.icon(
                    onPressed: () => _showAddQuantitySheet(context, item),
                    icon: const Icon(LucideIcons.plus, size: 14),
                    label: const Text('Add'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primarySoft,
                      foregroundColor: AppColors.primaryDark,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // 2.5 Subtract Quantity Action (Phases 11-14)
                  ElevatedButton.icon(
                    onPressed: () => _showSubtractQuantitySheet(context, item),
                    icon: const Icon(LucideIcons.minus, size: 14),
                    label: const Text('Subtract'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.errorBg,
                      foregroundColor: AppColors.error,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // 3. Delete Profile Action (§8.2)
                  IconButton(
                    onPressed: () => _showDeleteConfirmation(context, item),
                    icon: const Icon(
                      LucideIcons.trash2,
                      size: 18,
                      color: AppColors.error,
                    ),
                    tooltip: 'Delete Medicine Profile',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditMedicineIdentityDialog(
    BuildContext context,
    MedicineWithStock item,
  ) async {
    HapticFeedback.lightImpact();
    final med = item.medicine;
    final nameController = TextEditingController(text: med.name);

    String? errorText;
    bool isSaving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.xl),
              ),
              backgroundColor: AppColors.surface,
              surfaceTintColor: Colors.transparent,
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              title: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.primaryDark.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      LucideIcons.edit2,
                      size: 20,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit Medicine Name',
                          style: GoogleFonts.outfit(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Update medicine name',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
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
                      'MEDICINE NAME',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameController,
                      enabled: !isSaving,
                      textCapitalization: TextCapitalization.words,
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        hintText: 'e.g. Paracetamol 500 mg',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                            color: AppColors.primaryDark,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),

                    if (errorText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.outOfStockBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppColors.outOfStock.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              LucideIcons.alertCircle,
                              size: 16,
                              color: AppColors.outOfStock,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                errorText!,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.outOfStock,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    textStyle: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final newName = nameController.text.trim();

                          if (newName.isEmpty) {
                            setDialogState(
                              () =>
                                  errorText = 'Medicine name cannot be empty.',
                            );
                            return;
                          }

                          setDialogState(() {
                            isSaving = true;
                            errorText = null;
                          });

                          try {
                            final db = ref.read(databaseProvider);
                            await db.updateMedicineIdentity(
                              medicineId: med.id,
                              name: newName,
                            );

                            if (ctx.mounted) Navigator.pop(ctx);
                            if (context.mounted) {
                              showGreenSuccessSnackBar(
                                context,
                                'Medicine profile updated',
                              );
                            }
                          } on MedicineDuplicateException catch (e) {
                            setDialogState(() {
                              isSaving = false;
                              errorText = e.message;
                            });
                          } catch (e) {
                            setDialogState(() {
                              isSaving = false;
                              errorText = 'Failed to update medicine: $e';
                            });
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryDark,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          'Save Changes',
                          style: GoogleFonts.outfit(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showQuickEditUnitsPerSheet(
    BuildContext context,
    MedicineWithStock item,
  ) {
    if (item.medicine.soldAs != 'sheets') {
      return;
    }
    HapticFeedback.lightImpact();
    final med = item.medicine;
    final controller = TextEditingController(
      text: med.unitsPerSheet > 0 ? med.unitsPerSheet.toString() : '0',
    );
    final focusNode = FocusNode();
    String? errorText;
    bool isSaving = false;

    focusNode.addListener(() {
      if (focusNode.hasFocus && controller.text.isNotEmpty) {
        controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: controller.text.length,
        );
      }
    });

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.xl),
              ),
              backgroundColor: AppColors.surface,
              surfaceTintColor: Colors.transparent,
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.primaryVibrant.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Icon(
                      LucideIcons.packageCheck,
                      size: 20,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Units Per Sheet',
                          style: GoogleFonts.outfit(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          med.name,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'TABLETS / CAPSULES PER SHEET',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textMuted,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                    decoration: InputDecoration(
                      hintText: 'e.g. 10 or 15',
                      suffixText: 'units/sheet',
                      errorText: errorText,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      filled: true,
                      fillColor: AppColors.surfaceElevated,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(
                          color: AppColors.primaryDark,
                          width: 1.5,
                        ),
                      ),
                    ),
                    onSubmitted: (_) async {
                      if (isSaving) return;
                      final val = int.tryParse(controller.text.trim());
                      if (val == null || val <= 0) {
                        setDialogState(
                          () =>
                              errorText = 'Enter a valid number greater than 0',
                        );
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        errorText = null;
                      });
                      final db = ref.read(databaseProvider);
                      await db.updateMedicineUnitsPerSheet(med.id, val);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        showGreenSuccessSnackBar(
                          context,
                          'Units per sheet updated',
                        );
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    textStyle: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final val = int.tryParse(controller.text.trim());
                          if (val == null || val <= 0) {
                            setDialogState(
                              () => errorText =
                                  'Enter a valid number greater than 0',
                            );
                            return;
                          }
                          setDialogState(() {
                            isSaving = true;
                            errorText = null;
                          });
                          final db = ref.read(databaseProvider);
                          await db.updateMedicineUnitsPerSheet(med.id, val);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            showGreenSuccessSnackBar(
                              context,
                              'Units per sheet updated',
                            );
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryDark,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showQuickEditSellingPrice(
    BuildContext context,
    MedicineWithStock item,
  ) {
    HapticFeedback.lightImpact();
    final med = item.medicine;
    final isSheets = med.soldAs == 'sheets' && med.unitsPerSheet > 0;
    final ups = isSheets ? med.unitsPerSheet : 1;

    final unitPriceController = TextEditingController(
      text: med.sellingPrice.toStringAsFixed(2),
    );
    final sheetPriceController = TextEditingController(
      text: isSheets
          ? ((med.sellingPrice * ups) % 1 == 0
                ? (med.sellingPrice * ups).toInt().toString()
                : (med.sellingPrice * ups).toStringAsFixed(2))
          : '',
    );
    final unitFocusNode = FocusNode();
    final sheetFocusNode = FocusNode();
    bool isUpdatingPrice = false;
    String? errorText;
    bool isSaving = false;

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            void updateSheetFromUnit() {
              if (isUpdatingPrice || !isSheets) return;
              final uVal = double.tryParse(unitPriceController.text.trim());
              isUpdatingPrice = true;
              if (uVal != null && uVal >= 0) {
                final sVal = uVal * ups;
                sheetPriceController.text = (sVal % 1 == 0)
                    ? sVal.toInt().toString()
                    : sVal.toStringAsFixed(2);
              } else if (unitPriceController.text.trim().isEmpty) {
                sheetPriceController.text = '';
              }
              isUpdatingPrice = false;
            }

            void updateUnitFromSheet() {
              if (isUpdatingPrice || !isSheets) return;
              final sVal = double.tryParse(sheetPriceController.text.trim());
              isUpdatingPrice = true;
              if (sVal != null && sVal >= 0) {
                final uVal = sVal / ups;
                unitPriceController.text = (uVal % 1 == 0)
                    ? uVal.toInt().toString()
                    : uVal.toStringAsFixed(2);
              } else if (sheetPriceController.text.trim().isEmpty) {
                unitPriceController.text = '';
              }
              isUpdatingPrice = false;
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.xl),
              ),
              backgroundColor: AppColors.surface,
              surfaceTintColor: Colors.transparent,
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.primaryVibrant.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Icon(
                      LucideIcons.indianRupee,
                      size: 20,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Selling Price',
                          style: GoogleFonts.outfit(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          med.name,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Unit Selling Price
                    Text(
                      'SELLING PRICE PER BASE UNIT',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const Key('quick_edit_unit_price'),
                      controller: unitPriceController,
                      focusNode: unitFocusNode,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                      decoration: InputDecoration(
                        prefixText: '₹ ',
                        suffixText: '/ unit',
                        errorText: errorText,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        filled: true,
                        fillColor: AppColors.surfaceElevated,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                      ),
                      onChanged: (_) {
                        updateSheetFromUnit();
                        setDialogState(() {});
                      },
                    ),

                    if (isSheets) ...[
                      const SizedBox(height: 12),
                      Text(
                        'SELLING PRICE PER SHEET ($ups units/sheet)',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textMuted,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('quick_edit_sheet_price'),
                        controller: sheetPriceController,
                        focusNode: sheetFocusNode,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                        ),
                        decoration: InputDecoration(
                          prefixText: '₹ ',
                          suffixText: '/ sheet',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          filled: true,
                          fillColor: AppColors.surfaceElevated,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                              color: AppColors.border,
                            ),
                          ),
                        ),
                        onChanged: (_) {
                          updateUnitFromSheet();
                          setDialogState(() {});
                        },
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    textStyle: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  key: const Key('save_quick_edit_price_btn'),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final val = double.tryParse(
                            unitPriceController.text.trim(),
                          );
                          if (val == null || val < 0) {
                            setDialogState(
                              () => errorText =
                                  'Enter a valid non-negative price',
                            );
                            return;
                          }
                          setDialogState(() {
                            isSaving = true;
                            errorText = null;
                          });
                          final db = ref.read(databaseProvider);
                          await db.updateMedicineSellingPrice(med.id, val);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            showGreenSuccessSnackBar(
                              context,
                              'Selling price updated',
                            );
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryDark,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

// -------------------------------------------------------------
// ISOLATED KEYBOARD PADDING WRAPPER
// Isolates keyboard inset (viewInsets) updates from rebuilding the entire modal sheet.
// When the soft keyboard animates open/close, only this lightweight wrapper rebuilds
// and updates bottom padding, sparing the entire form and input tree from rebuild thrashing.
// -------------------------------------------------------------

class _ModalSheetKeyboardPadding extends StatelessWidget {
  final Widget child;

  const _ModalSheetKeyboardPadding({required this.child});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: MediaQuery.removeViewInsets(
        removeBottom: true,
        context: context,
        child: child,
      ),
    );
  }
}

// -------------------------------------------------------------
// SELECTABLE SOLD AS CARD (§1)
// -------------------------------------------------------------

class _SoldAsSelectableCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _SoldAsSelectableCard({
    super.key,
    required this.title,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.primarySoft
                : AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.border,
              width: isSelected ? 2.0 : 1.2,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.primary : AppColors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? AppColors.primary : AppColors.border,
                    width: 1,
                  ),
                ),
                child: Icon(
                  icon,
                  size: 16,
                  color: isSelected ? Colors.white : AppColors.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    letterSpacing: 0.2,
                    color: isSelected
                        ? AppColors.primaryDark
                        : AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 4),
                const Icon(
                  LucideIcons.checkCircle2,
                  size: 16,
                  color: AppColors.primary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// STORAGE LIST ITEM SEALED HIERARCHY
// -------------------------------------------------------------

sealed class _StorageListItem {
  const _StorageListItem();
}

class _StorageHeaderItem extends _StorageListItem {
  final Key key;
  final String title;
  final String subtitle;
  final int count;
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color titleColor;
  final Color subtitleColor;
  final Color badgeBgColor;
  final Color badgeBorderColor;
  final Color badgeTextColor;
  final bool isFirst;

  const _StorageHeaderItem({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.count,
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.titleColor,
    required this.subtitleColor,
    required this.badgeBgColor,
    required this.badgeBorderColor,
    required this.badgeTextColor,
    this.isFirst = false,
  });
}

class _StorageMedicineItem extends _StorageListItem {
  final MedicineWithStock item;
  const _StorageMedicineItem(this.item);
}

class _StorageFooterItem extends _StorageListItem {
  const _StorageFooterItem();
}

// -------------------------------------------------------------
// ADD MEDICINE MODAL SHEET (§4, §5, §9, §10, §19)
// -------------------------------------------------------------

// Public classes and typedefs for testability
typedef EditMedicineModalSheet = _EditMedicineModalSheet;

class AddMedicineModalSheet extends ConsumerStatefulWidget {
  final String? initialName;
  final String? initialStrength;
  final String? initialCompany;
  final int? initialUnitsPerSheet;
  final String? initialSoldAs;
  final double? initialMinThreshold;
  final String? initialHsnCode;
  final double? initialGstPercentage;
  final bool? initialIsPrescriptionRequired;

  const AddMedicineModalSheet({
    super.key,
    this.initialName,
    this.initialStrength,
    this.initialCompany,
    this.initialUnitsPerSheet,
    this.initialSoldAs,
    this.initialMinThreshold,
    this.initialHsnCode,
    this.initialGstPercentage,
    this.initialIsPrescriptionRequired,
    this.initialDiscountPercent,
  });

  final double? initialDiscountPercent;

  @override
  ConsumerState<AddMedicineModalSheet> createState() =>
      _AddMedicineModalSheetState();
}

class _AddMedicineModalSheetState
    extends ConsumerState<AddMedicineModalSheet> {
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _placementController = TextEditingController();
  final _unitPriceController = TextEditingController();
  final _sheetPriceController = TextEditingController();
  final _minStockController = TextEditingController();
  final _initialQuantityController = TextEditingController();
  final _unitsPerSheetController = TextEditingController();
  final _hsnController = TextEditingController();
  final _gstController = TextEditingController();
  final _discountController = TextEditingController(text: '0');

  // Pre-allocated, stable FocusNodes for all form fields
  final _nameFocusNode = FocusNode();
  final _placementFocusNode = FocusNode();
  final _unitsPerSheetFocusNode = FocusNode();
  final _unitPriceFocusNode = FocusNode();
  final _sheetPriceFocusNode = FocusNode();
  final _minStockFocusNode = FocusNode();
  final _initialQuantityFocusNode = FocusNode();
  final _hsnFocusNode = FocusNode();
  final _gstFocusNode = FocusNode();
  final _discountFocusNode = FocusNode();

  String _soldAs = 'sheets';
  // Mutually exclusive quantity mode (§4): 'units' vs 'sheets'
  String _addQuantityMode = 'sheets';
  bool _isPrescriptionRequired = false;
  bool _isSaving = false;
  bool _isUpdatingPrice = false;
  bool _userEditedMinStock = false;
  String _lastEditedPrice = 'unit';

  Medicine? _selectedExistingMedicine;
  String? _origName;

  List<Medicine> _matchingExistingProfiles = [];
  Timer? _nameDebounceTimer;
  String _lastQueriedName = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialName != null) {
      _nameController.text = combineMedicineNameAndStrength(
        widget.initialName!,
        widget.initialStrength,
      );
    }
    final initUps = widget.initialUnitsPerSheet;
    _unitsPerSheetController.text = (initUps != null && initUps >= 0)
        ? initUps.toString()
        : '0';
    _unitsPerSheetFocusNode.addListener(() {
      if (_unitsPerSheetFocusNode.hasFocus) {
        _unitsPerSheetController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _unitsPerSheetController.text.length,
        );
      }
    });
    if (widget.initialSoldAs != null) {
      _soldAs = widget.initialSoldAs!;
      _addQuantityMode = widget.initialSoldAs!;
    }
    if (widget.initialMinThreshold != null) {
      _minStockController.text = widget.initialMinThreshold!.toInt().toString();
      _userEditedMinStock = true;
    } else {
      _minStockController.text = (_soldAs == 'sheets') ? '30' : '10';
    }
    _discountFocusNode.addListener(() {
      if (_discountFocusNode.hasFocus) {
        _discountController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _discountController.text.length,
        );
      }
    });
    if (widget.initialHsnCode != null && widget.initialHsnCode!.isNotEmpty) {
      _hsnController.text = widget.initialHsnCode!;
    }
    if (widget.initialGstPercentage != null) {
      final g = widget.initialGstPercentage!;
      _gstController.text =
          (g % 1 == 0) ? g.toInt().toString() : g.toStringAsFixed(1);
    }
    if (widget.initialIsPrescriptionRequired != null) {
      _isPrescriptionRequired = widget.initialIsPrescriptionRequired!;
    }
    if (widget.initialDiscountPercent != null) {
      final d = widget.initialDiscountPercent!;
      _discountController.text =
          (d % 1 == 0) ? d.toInt().toString() : d.toStringAsFixed(1);
    }
    _nameController.addListener(_onNameChanged);
    if (widget.initialName != null) {
      _lastQueriedName = widget.initialName!.trim();
      _onNameChanged();
    }
  }

  @override
  void dispose() {
    _nameDebounceTimer?.cancel();
    _nameController.removeListener(_onNameChanged);
    _nameFocusNode.dispose();
    _placementFocusNode.dispose();
    _unitsPerSheetFocusNode.dispose();
    _unitPriceFocusNode.dispose();
    _sheetPriceFocusNode.dispose();
    _minStockFocusNode.dispose();
    _initialQuantityFocusNode.dispose();
    _hsnFocusNode.dispose();
    _gstFocusNode.dispose();
    _discountFocusNode.dispose();
    _nameController.dispose();
    _placementController.dispose();
    _unitPriceController.dispose();
    _sheetPriceController.dispose();
    _minStockController.dispose();
    _initialQuantityController.dispose();
    _unitsPerSheetController.dispose();
    _hsnController.dispose();
    _gstController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  void _syncSheetFromUnit() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    _lastEditedPrice = 'unit';
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;
    final unitVal = double.tryParse(_unitPriceController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (unitVal != null && unitVal >= 0) {
        final sheetVal = unitVal * ups;
        final newText = (sheetVal % 1 == 0)
            ? sheetVal.toInt().toString()
            : sheetVal.toStringAsFixed(2);
        if (_sheetPriceController.text != newText) {
          _sheetPriceController.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: newText.length),
          );
        }
      } else if (_unitPriceController.text.trim().isEmpty) {
        if (_sheetPriceController.text.isNotEmpty) {
          _sheetPriceController.value = TextEditingValue.empty;
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _syncUnitFromSheet() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    _lastEditedPrice = 'sheet';
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;
    final sheetVal = double.tryParse(_sheetPriceController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (sheetVal != null && sheetVal >= 0) {
        final unitVal = sheetVal / ups;
        final newText = (unitVal % 1 == 0)
            ? unitVal.toInt().toString()
            : unitVal.toStringAsFixed(2);
        if (_unitPriceController.text != newText) {
          _unitPriceController.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: newText.length),
          );
        }
      } else if (_sheetPriceController.text.trim().isEmpty) {
        if (_unitPriceController.text.isNotEmpty) {
          _unitPriceController.value = TextEditingValue.empty;
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _syncOnUnitsPerSheetChanged() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;
    _isUpdatingPrice = true;
    try {
      if (_lastEditedPrice == 'sheet') {
        final sheetVal = double.tryParse(_sheetPriceController.text.trim());
        if (sheetVal != null && sheetVal >= 0) {
          final unitVal = sheetVal / ups;
          final newText = (unitVal % 1 == 0)
              ? unitVal.toInt().toString()
              : unitVal.toStringAsFixed(2);
          if (_unitPriceController.text != newText) {
            _unitPriceController.value = TextEditingValue(
              text: newText,
              selection: TextSelection.collapsed(offset: newText.length),
            );
          }
        }
      } else {
        final unitVal = double.tryParse(_unitPriceController.text.trim());
        if (unitVal != null && unitVal >= 0) {
          final sheetVal = unitVal * ups;
          final newText = (sheetVal % 1 == 0)
              ? sheetVal.toInt().toString()
              : sheetVal.toStringAsFixed(2);
          if (_sheetPriceController.text != newText) {
            _sheetPriceController.value = TextEditingValue(
              text: newText,
              selection: TextSelection.collapsed(offset: newText.length),
            );
          }
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _onNameChanged() {
    final text = _nameController.text.trim();
    if (text == _lastQueriedName) return;
    _lastQueriedName = text;
    _nameDebounceTimer?.cancel();
    _nameDebounceTimer = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted) return;
      final currentText = _nameController.text.trim();
      // If an existing medicine is selected and its name matches, don't show suggestions (Req 2)
      if (_selectedExistingMedicine != null && currentText == _origName) {
        if (_matchingExistingProfiles.isNotEmpty && mounted) {
          setState(() => _matchingExistingProfiles = []);
        }
        return;
      }

      if (currentText.isNotEmpty) {
        final db = ref.read(databaseProvider);
        final list = await db.findExistingProfilesByName(
          currentText,
          limit: 20,
        );
        if (mounted) {
          setState(() => _matchingExistingProfiles = list);
        }
      } else {
        if (_matchingExistingProfiles.isNotEmpty && mounted) {
          setState(() => _matchingExistingProfiles = []);
        }
      }
    });
  }

  void _handleClearSelectedMedicine() {
    setState(() {
      _selectedExistingMedicine = null;
      _origName = null;
      _lastQueriedName = '';
      _nameController.clear();
      _placementController.clear();
      _unitPriceController.clear();
      _sheetPriceController.clear();
      _minStockController.text = '30';
      _userEditedMinStock = false;
      _initialQuantityController.clear();
      _unitsPerSheetController.text = '0';
      _discountController.text = '0';
      _soldAs = 'sheets';
      _addQuantityMode = 'sheets';
      _hsnController.clear();
      _gstController.clear();
      _matchingExistingProfiles = [];
    });
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final placement = _placementController.text.trim();
    final sellingPrice = double.parse(_unitPriceController.text.trim());
    final minStock = double.tryParse(_minStockController.text.trim()) ?? 0.0;
    final unitsPerSheet = _soldAs == 'sheets'
        ? (int.tryParse(_unitsPerSheetController.text.trim()) ?? 0)
        : 1;
    if (_soldAs == 'sheets' && unitsPerSheet <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter valid Units Per Sheet (> 0)'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    // Check if user selected an existing profile and modified identity fields (Req 5)
    if (_selectedExistingMedicine != null && _origName != null) {
      final isIdentityChanged =
          (name.toLowerCase() != _origName!.toLowerCase());

      if (isIdentityChanged) {
        final confirmNewProfile = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            title: Row(
              children: [
                const Icon(
                  LucideIcons.alertCircle,
                  color: AppColors.primary,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Create New Profile?',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
            content: Text(
              'You have changed the medicine profile details. This will create a new medicine profile. Do you want to continue?',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                ),
                child: const Text('Create New Profile'),
              ),
            ],
          ),
        );

        if (confirmNewProfile != true) return;
        _selectedExistingMedicine = null;
        _origName = null;
      }
    }

    setState(() => _isSaving = true);

    try {
      final db = ref.read(databaseProvider);

      // Duplicate Prevention Check: Only block if already an active stocked profile
      final existing = await db.findMedicineByIdentity(name);
      if (existing != null) {
        final isUnstockedCatalogue = !existing.isDeleted &&
            !existing.hasEverBeenStocked &&
            existing.inventoryQuantity <= 0;

        if (!isUnstockedCatalogue) {
          if (mounted) {
            setState(() => _isSaving = false);
            _showDuplicateFoundDialog(existing);
          }
          return;
        }
      }

      final hsnCode = _hsnController.text.trim().isEmpty ? null : _hsnController.text.trim();
      final gstPercentage = double.tryParse(_gstController.text.trim());
      final discountPercent =
          double.tryParse(_discountController.text.trim()) ?? 0.0;

      final newMedId = await db.addMedicineWithInitialStock(
        name: name,
        placement: placement,
        soldAs: _soldAs,
        unitsPerSheet: unitsPerSheet,
        sellingPrice: sellingPrice,
        minStockThreshold: minStock,
        initialQuantity: 0.0,
        isQuantityInSheets: false,
        hsnCode: hsnCode,
        gstPercentage: gstPercentage,
        isPrescriptionRequired: _isPrescriptionRequired,
        discountPercent: discountPercent.clamp(0.0, 100.0),
      );

      HapticFeedback.heavyImpact();

      if (mounted) {
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.pop(context, newMedId);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        if (e is MedicineDuplicateException) {
          _showDuplicateFoundDialog(e.existing);
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _addStockDirectlyToExisting(Medicine existing) async {
    final qty = double.tryParse(_initialQuantityController.text.trim()) ?? 0.0;
    if (qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter a valid initial quantity to add to this profile.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final db = ref.read(databaseProvider);
    final item = await db.getMedicineWithStockById(existing.id);
    if (item == null || !mounted) return;

    final isUnitsOnly = existing.soldAs == 'units';
    final isSheets =
        _soldAs == 'sheets' && _addQuantityMode == 'sheets' && !isUnitsOnly;
    final ups = existing.unitsPerSheet;
    final addedUnits = isSheets ? qty * ups : qty;
    final currentStockUnits = item.totalStock;
    final newStockUnits = currentStockUnits + addedUnits;

    final String confirmMessage;
    if (isSheets) {
      final currentSheets = currentStockUnits / ups;
      final newSheets = newStockUnits / ups;
      final currentStr = currentSheets % 1 == 0
          ? currentSheets.toInt().toString()
          : currentSheets.toStringAsFixed(1);
      final newStr = newSheets % 1 == 0
          ? newSheets.toInt().toString()
          : newSheets.toStringAsFixed(1);
      final addStr = qty % 1 == 0
          ? qty.toInt().toString()
          : qty.toStringAsFixed(1);
      confirmMessage =
          'Add $addStr sheets to this medicine?\n\nCurrent quantity: $currentStr sheets\nNew quantity: $newStr sheets';
    } else {
      final currentStr = currentStockUnits % 1 == 0
          ? currentStockUnits.toInt().toString()
          : currentStockUnits.toStringAsFixed(1);
      final newStr = newStockUnits % 1 == 0
          ? newStockUnits.toInt().toString()
          : newStockUnits.toStringAsFixed(1);
      final addStr = qty % 1 == 0
          ? qty.toInt().toString()
          : qty.toStringAsFixed(1);
      confirmMessage =
          'Add $addStr units to this medicine?\n\nCurrent quantity: $currentStr units\nNew quantity: $newStr units';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.packagePlus,
              color: AppColors.primary,
              size: 22,
            ),
            const SizedBox(width: 8),
            Text(
              'Confirm Stock Addition',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Text(
          confirmMessage,
          style: GoogleFonts.inter(fontSize: 14, color: AppColors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await db.addQuantityToExistingMedicine(
      medicineId: existing.id,
      quantity: qty,
      isSheets: isSheets,
    );
    HapticFeedback.heavyImpact();

    if (!mounted) return;
    Navigator.pop(context);

    if (mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _AddStockSuccessDialog(
          medicineName: existing.name,
          addedUnits: addedUnits,
          previousQuantity: currentStockUnits,
          newQuantity: newStockUnits,
          onDone: () {},
        ),
      );
    }
  }

  void _showDuplicateFoundDialog(Medicine existing) {
    showDialog(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertCircle,
              color: AppColors.error,
              size: 24,
            ),
            const SizedBox(width: 8),
            Text(
              'Medicine Profile Already Exists',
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
              'The same medicine name, strength, and company already exist in Medicine Storage.',
              style: GoogleFonts.inter(fontSize: 13, height: 1.4),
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
                    existing.name,
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  Text(
                    'Placement: ${existing.placement.trim().isNotEmpty ? existing.placement.trim() : "-"}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Profile already exists. Add stock to existing profile?',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _addStockDirectlyToExisting(existing);
            },
            child: const Text('Add Stock to Existing Profile'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    return _ModalSheetKeyboardPadding(
      child: RepaintBoundary(
        child: Container(
          padding: EdgeInsets.only(
            top: 20,
            left: 20,
            right: 20,
            bottom: math.max(navBottom, 16.0),
          ),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Add New Medicine Profile',
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('btn_close_add_medicine'),
                        icon: const Icon(LucideIcons.x, size: 22),
                        color: AppColors.textSecondary,
                        splashRadius: 20,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        tooltip: 'Close',
                        onPressed: () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Medicine Name with live suggestions
                  TextFormField(
                    controller: _nameController,
                    focusNode: _nameFocusNode,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Medicine Name *',
                      hintText: 'e.g. Paracetamol',
                      prefixIcon: const Icon(LucideIcons.pill, size: 18),
                      suffixIcon: _selectedExistingMedicine != null
                          ? IconButton(
                              icon: const Icon(
                                LucideIcons.x,
                                size: 18,
                                color: AppColors.textSecondary,
                              ),
                              onPressed: _handleClearSelectedMedicine,
                              tooltip: 'Clear Selected Medicine',
                            )
                          : null,
                    ),
                    validator: (val) => (val == null || val.trim().isEmpty)
                        ? 'Enter medicine name'
                        : null,
                  ),

                  if (_selectedExistingMedicine != null) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(color: AppColors.primaryLight),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.checkCircle2,
                            size: 14,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Selected: ${_selectedExistingMedicine!.name}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Matching profiles suggestion list constrained to max 4 visible (§4, §19)
                  if (_matchingExistingProfiles.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Existing matching profiles in database:',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 180),
                            child: Scrollbar(
                              thumbVisibility:
                                  _matchingExistingProfiles.length > 4,
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount: _matchingExistingProfiles.length,
                                separatorBuilder: (context, index) =>
                                    const Divider(height: 1),
                                itemBuilder: (ctx, idx) {
                                  final m = _matchingExistingProfiles[idx];
                                  return InkWell(
                                    onTap: () {
                                      _selectedExistingMedicine = m;
                                      _origName = m.name;
                                      _lastQueriedName = m.name;
                                      _nameController.text = m.name;
                                      _placementController.text = m.placement;
                                      _unitPriceController.text = m.sellingPrice
                                          .toStringAsFixed(2);
                                      if (m.soldAs == 'sheets' &&
                                          m.unitsPerSheet > 0) {
                                        final sp =
                                            m.sellingPrice * m.unitsPerSheet;
                                        _sheetPriceController.text =
                                            (sp % 1 == 0)
                                            ? sp.toInt().toString()
                                            : sp.toStringAsFixed(2);
                                      } else {
                                        _sheetPriceController.clear();
                                      }
                                      _minStockController.text = m.minStockThreshold > 0
                                          ? m.minStockThreshold.toInt().toString()
                                          : (m.soldAs == 'sheets' ? '30' : '10');
                                      _userEditedMinStock = m.minStockThreshold > 0;
                                      _unitsPerSheetController.text = m
                                          .unitsPerSheet
                                          .toString();
                                      _soldAs = m.soldAs;
                                      _addQuantityMode = m.soldAs == 'units'
                                          ? 'units'
                                          : 'sheets';
                                      _hsnController.text = m.hsnCode ?? '';
                                      _gstController.text = m.gstPercentage != null
                                          ? (m.gstPercentage! % 1 == 0
                                              ? m.gstPercentage!.toInt().toString()
                                              : m.gstPercentage!.toString())
                                          : '';
                                      _matchingExistingProfiles = [];
                                      setState(() {});
                                    },
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.sm,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                        horizontal: 4,
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            LucideIcons.pill,
                                            size: 16,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              m.name,
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const Icon(
                                            LucideIcons.arrowUpRight,
                                            size: 14,
                                            color: AppColors.textMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),



                  // Medicine Placement (Compact, Optional §1)
                  TextFormField(
                    controller: _placementController,
                    focusNode: _placementFocusNode,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      labelText: 'Placement (Rack / Shelf / Drawer) — Optional',
                      hintText: 'e.g. Rack A3, Shelf B2',
                      prefixIcon: Icon(LucideIcons.mapPin, size: 16),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Sold As Selection Header
                  Text(
                    'Sold As *',
                    style: GoogleFonts.outfit(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _SoldAsSelectableCard(
                          key: const ValueKey('sold_as_sheets_card'),
                          title: 'SHEETS / TABLETS',
                          icon: LucideIcons.layers,
                          isSelected: _soldAs == 'sheets',
                          onTap: () {
                            if (_soldAs != 'sheets') {
                              setState(() {
                                _soldAs = 'sheets';
                                _addQuantityMode = 'sheets';
                                _syncSheetFromUnit();
                                if (!_userEditedMinStock ||
                                    _minStockController.text.trim().isEmpty ||
                                    _minStockController.text.trim() == '10') {
                                  _minStockController.text = '30';
                                  _userEditedMinStock = false;
                                }
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _SoldAsSelectableCard(
                          key: const ValueKey('sold_as_units_card'),
                          title: 'Single Item',
                          icon: LucideIcons.pill,
                          isSelected: _soldAs == 'units',
                          onTap: () {
                            if (_soldAs != 'units') {
                              setState(() {
                                _soldAs = 'units';
                                _addQuantityMode = 'units';
                                _sheetPriceController.clear();
                                if (!_userEditedMinStock ||
                                    _minStockController.text.trim().isEmpty ||
                                    _minStockController.text.trim() == '30') {
                                  _minStockController.text = '10';
                                  _userEditedMinStock = false;
                                }
                              });
                            }
                          },
                        ),
                      ),
                    ],
                  ),

                  // Units Per Sheet (Visible ONLY when Sheets / Tablets is selected)
                  if (_soldAs == 'sheets')
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextFormField(
                        key: const Key('input_add_med_units_per_sheet'),
                        controller: _unitsPerSheetController,
                        focusNode: _unitsPerSheetFocusNode,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          labelText: 'Units Per Sheet *',
                          hintText: '0',
                          prefixIcon: Icon(LucideIcons.hash, size: 16),
                        ),
                        onChanged: (_) {
                          _syncOnUnitsPerSheetChanged();
                        },
                        validator: (val) {
                          if (_soldAs == 'sheets') {
                            final parsed = int.tryParse((val ?? '').trim());
                            if (parsed == null || parsed <= 0) {
                              return 'Units per sheet is required (> 0)';
                            }
                          }
                          return null;
                        },
                      ),
                    ),

                  // Minimum Stock (Mandatory, dynamically populated based on unit)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: TextFormField(
                      controller: _minStockController,
                      focusNode: _minStockFocusNode,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Minimum Stock *',
                        hintText: _soldAs == 'sheets' ? '30' : '10',
                        suffixText: 'units',
                      ),
                      onChanged: (_) {
                        _userEditedMinStock = true;
                      },
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Minimum stock is required';
                        }
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed < 0) {
                          return 'Enter a valid minimum stock';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Selling Price (Dual Base & Sheet §7, §8)
                  if (_soldAs == 'sheets') ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_add_med_unit_price'),
                            controller: _unitPriceController,
                            focusNode: _unitPriceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Unit Selling Price *',
                              hintText: '2.00',
                              prefixText: '₹ ',
                              suffixText: '/ unit',
                            ),
                            onChanged: (_) => _syncSheetFromUnit(),
                            validator: (val) {
                              final parsed = double.tryParse(val ?? '');
                              if (parsed == null || parsed <= 0) {
                                return 'Invalid price';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_add_med_sheet_price'),
                            controller: _sheetPriceController,
                            focusNode: _sheetPriceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Sheet Selling Price *',
                              hintText: '20.00',
                              prefixText: '₹ ',
                              suffixText: '/ sheet',
                            ),
                            onChanged: (_) => _syncUnitFromSheet(),
                            validator: (val) {
                              if (_soldAs == 'sheets') {
                                final parsed = double.tryParse(val ?? '');
                                if (parsed == null || parsed <= 0) {
                                  return 'Invalid price';
                                }
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    TextFormField(
                      key: const Key('input_add_med_unit_price'),
                      controller: _unitPriceController,
                      focusNode: _unitPriceFocusNode,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Unit Selling Price *',
                        hintText: '2.00',
                        prefixText: '₹ ',
                        suffixText: '/ unit',
                      ),
                      validator: (val) {
                        final parsed = double.tryParse(val ?? '');
                        if (parsed == null || parsed <= 0) {
                          return 'Invalid price';
                        }
                        return null;
                      },
                    ),
                  ],
                  const SizedBox(height: 12),

                  // Medicine Discount (%)
                  TextFormField(
                    key: const Key('input_add_med_discount'),
                    controller: _discountController,
                    focusNode: _discountFocusNode,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Medicine Discount (%)',
                      hintText: '0',
                      prefixIcon: Icon(LucideIcons.percent, size: 16),
                      suffixText: '%',
                    ),
                    onTap: () {
                      _discountController.selection = TextSelection(
                        baseOffset: 0,
                        extentOffset: _discountController.text.length,
                      );
                    },
                    validator: (val) {
                      if (val != null && val.trim().isNotEmpty) {
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed < 0 || parsed > 100) {
                          return 'Enter a discount between 0% and 100%';
                        }
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),

                  // -------------------------------------------------------------
                  // MUTUALLY EXCLUSIVE INITIAL QUANTITY ADDITION (§4)
                  // Option 1: Individual Units
                  // Option 2: Sheets/Tablets
                  // -------------------------------------------------------------
                  // -------------------------------------------------------------
                  // HSN CODE & GST PERCENTAGE (OPTIONAL §4, §5)
                  // -------------------------------------------------------------
                  Container(
                    padding: const EdgeInsets.all(14),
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
                              LucideIcons.receipt,
                              size: 16,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tax & Compliance Details (Optional)',
                                style: GoogleFonts.outfit(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // HSN Code Field with Google Search Trigger
                        TextFormField(
                          controller: _hsnController,
                          focusNode: _hsnFocusNode,
                          keyboardType: TextInputType.text,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: 'HSN Code — Optional',
                            hintText: 'e.g. 3004 90 69',
                            prefixIcon: const Icon(LucideIcons.fileText, size: 16),
                            suffixIcon: IconButton(
                              icon: const Icon(LucideIcons.search, size: 18),
                              color: AppColors.primary,
                              tooltip: 'Search HSN & GST on Google',
                              onPressed: () {
                                HsnSearchService.performHsnGstLookup(
                                  context: context,
                                  name: _nameController.text,
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // GST Percentage Field — Manual Numeric Entry (Predefined fixed chips removed)
                        TextFormField(
                          controller: _gstController,
                          focusNode: _gstFocusNode,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'GST Percentage (%) — Optional',
                            hintText: 'Enter GST % (e.g. 5, 12, 18)',
                            prefixIcon: Icon(LucideIcons.percent, size: 16),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 12),

                        // Prescription Required / H1 Flag (§4)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          _isPrescriptionRequired
                                              ? LucideIcons.fileWarning
                                              : LucideIcons.fileCheck,
                                          size: 16,
                                          color: _isPrescriptionRequired
                                              ? AppColors.warning
                                              : AppColors.primary,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Prescription Required',
                                            style: GoogleFonts.outfit(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Classify as Schedule H / H1 prescription medicine',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ChoiceChip(
                                    key: const Key('prescription_required_yes_chip'),
                                    label: const Text('YES'),
                                    selected: _isPrescriptionRequired,
                                    onSelected: (val) {
                                      if (val) setState(() => _isPrescriptionRequired = true);
                                    },
                                    selectedColor: AppColors.warning,
                                    labelStyle: TextStyle(
                                      color: _isPrescriptionRequired
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  const SizedBox(width: 6),
                                  ChoiceChip(
                                    key: const Key('prescription_required_no_chip'),
                                    label: const Text('NO'),
                                    selected: !_isPrescriptionRequired,
                                    onSelected: (val) {
                                      if (val) setState(() => _isPrescriptionRequired = false);
                                    },
                                    selectedColor: AppColors.primary,
                                    labelStyle: TextStyle(
                                      color: !_isPrescriptionRequired
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Save & Initialize Stock Button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('save_and_initialize_stock_btn'),
                      onPressed: _isSaving ? null : _handleSave,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: _isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'SAVE & INITIALIZE STOCK',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 0.5,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// EDIT MEDICINE MODAL SHEET (§1, §2, §3, §4, §5, §6, §7)
// -------------------------------------------------------------

class _EditMedicineModalSheet extends ConsumerStatefulWidget {
  final MedicineWithStock item;

  const _EditMedicineModalSheet({required this.item});

  @override
  ConsumerState<_EditMedicineModalSheet> createState() =>
      _EditMedicineModalSheetState();
}

class _EditMedicineModalSheetState
    extends ConsumerState<_EditMedicineModalSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _placementController;
  late TextEditingController _unitPriceController;
  late TextEditingController _sheetPriceController;
  late TextEditingController _minStockController;
  late TextEditingController _unitsPerSheetController;
  late TextEditingController _hsnController;
  late TextEditingController _gstController;
  late TextEditingController _discountController;

  final FocusNode _nameFocusNode = FocusNode();
  final FocusNode _placementFocusNode = FocusNode();
  final FocusNode _unitPriceFocusNode = FocusNode();
  final FocusNode _sheetPriceFocusNode = FocusNode();
  final FocusNode _minStockFocusNode = FocusNode();
  final FocusNode _unitsPerSheetFocusNode = FocusNode();
  final FocusNode _hsnFocusNode = FocusNode();
  final FocusNode _gstFocusNode = FocusNode();
  final FocusNode _discountFocusNode = FocusNode();

  late String _soldAs; // 'sheets' vs 'units'
  late bool _isPrescriptionRequired;
  bool _isSaving = false;
  bool _isUpdatingPrice = false;
  String _lastEditedPrice = 'unit';
  List<MedicineBatch> _batches = [];
  bool _isLoadingBatches = true;

  @override
  void initState() {
    super.initState();
    final med = widget.item.medicine;
    _soldAs = med.soldAs;
    _isPrescriptionRequired = med.isPrescriptionRequired;
    _batches = List<MedicineBatch>.from(widget.item.batches);
    _nameController = TextEditingController(text: med.name);
    _placementController = TextEditingController(text: med.placement);
    _unitPriceController = TextEditingController(
      text: med.sellingPrice.toStringAsFixed(2),
    );
    final initialSheetPrice = (med.soldAs == 'sheets' && med.unitsPerSheet > 0)
        ? (med.sellingPrice * med.unitsPerSheet)
        : 0.0;
    _sheetPriceController = TextEditingController(
      text: (med.soldAs == 'sheets' && med.unitsPerSheet > 0)
          ? ((initialSheetPrice % 1 == 0)
                ? initialSheetPrice.toInt().toString()
                : initialSheetPrice.toStringAsFixed(2))
          : '',
    );
    _minStockController = TextEditingController(
      text: med.minStockThreshold.toInt().toString(),
    );
    _unitsPerSheetController = TextEditingController(
      text: med.unitsPerSheet.toString(),
    );
    _hsnController = TextEditingController(text: med.hsnCode ?? '');
    _gstController = TextEditingController(
      text: med.gstPercentage != null
          ? (med.gstPercentage! % 1 == 0
              ? med.gstPercentage!.toInt().toString()
              : med.gstPercentage!.toStringAsFixed(1))
          : '',
    );
    _discountController = TextEditingController(
      text: (med.discountPercent % 1 == 0)
          ? med.discountPercent.toInt().toString()
          : med.discountPercent.toStringAsFixed(1),
    );
    _loadProfileBatches();
  }

  Future<void> _loadProfileBatches() async {
    try {
      final db = ref.read(databaseProvider);
      final rows = await db.getBatchesForMedicine(widget.item.medicine.id);
      if (mounted) {
        setState(() {
          _batches = rows;
          _isLoadingBatches = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingBatches = false);
      }
    }
  }

  Future<void> _handleEditBatchFromProfile(MedicineBatch batch) async {
    final baseMed = widget.item.medicine;
    final parsedUps =
        int.tryParse(_unitsPerSheetController.text.trim()) ??
        baseMed.unitsPerSheet;
    final effectiveUps = _soldAs == 'units' ? 1 : (parsedUps > 0 ? parsedUps : 1);
    final previewMed = baseMed.copyWith(
      soldAs: _soldAs,
      unitsPerSheet: effectiveUps,
    );

    final result = await showEditBatchDetailsDialog(
      context: context,
      medicine: previewMed,
      batch: batch,
    );
    if (result == null || !mounted) return;

    final db = ref.read(databaseProvider);
    try {
      await db.updateBatchDetails(
        batchId: batch.id,
        quantity: result.quantity,
        batchNumber: result.batchNumber,
        expiryDate: result.expiryDate,
        purchasePrice: result.purchasePrice,
        reminderDays: result.reminderDays,
      );
      ref.invalidate(recentTenBatchesStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);
      ref.invalidate(allBatchesWithMedicineStreamProvider);

      await _loadProfileBatches();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Batch ${result.batchNumber} updated successfully.',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _syncSheetFromUnit() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    _lastEditedPrice = 'unit';
    final ups =
        int.tryParse(_unitsPerSheetController.text.trim()) ??
        widget.item.medicine.unitsPerSheet;
    if (ups <= 0) return;
    final unitVal = double.tryParse(_unitPriceController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (unitVal != null && unitVal >= 0) {
        final sheetVal = unitVal * ups;
        final newText = (sheetVal % 1 == 0)
            ? sheetVal.toInt().toString()
            : sheetVal.toStringAsFixed(2);
        if (_sheetPriceController.text != newText) {
          _sheetPriceController.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: newText.length),
          );
        }
      } else if (_unitPriceController.text.trim().isEmpty) {
        if (_sheetPriceController.text.isNotEmpty) {
          _sheetPriceController.value = TextEditingValue.empty;
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _syncUnitFromSheet() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    _lastEditedPrice = 'sheet';
    final ups =
        int.tryParse(_unitsPerSheetController.text.trim()) ??
        widget.item.medicine.unitsPerSheet;
    if (ups <= 0) return;
    final sheetVal = double.tryParse(_sheetPriceController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (sheetVal != null && sheetVal >= 0) {
        final unitVal = sheetVal / ups;
        final newText = (unitVal % 1 == 0)
            ? unitVal.toInt().toString()
            : unitVal.toStringAsFixed(2);
        if (_unitPriceController.text != newText) {
          _unitPriceController.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: newText.length),
          );
        }
      } else if (_sheetPriceController.text.trim().isEmpty) {
        if (_unitPriceController.text.isNotEmpty) {
          _unitPriceController.value = TextEditingValue.empty;
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _syncOnUnitsPerSheetChanged() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    final ups =
        int.tryParse(_unitsPerSheetController.text.trim()) ??
        widget.item.medicine.unitsPerSheet;
    if (ups <= 0) return;
    _isUpdatingPrice = true;
    try {
      if (_lastEditedPrice == 'sheet') {
        final sheetVal = double.tryParse(_sheetPriceController.text.trim());
        if (sheetVal != null && sheetVal >= 0) {
          final unitVal = sheetVal / ups;
          final newText = (unitVal % 1 == 0)
              ? unitVal.toInt().toString()
              : unitVal.toStringAsFixed(2);
          if (_unitPriceController.text != newText) {
            _unitPriceController.value = TextEditingValue(
              text: newText,
              selection: TextSelection.collapsed(offset: newText.length),
            );
          }
        }
      } else {
        final unitVal = double.tryParse(_unitPriceController.text.trim());
        if (unitVal != null && unitVal >= 0) {
          final sheetVal = unitVal * ups;
          final newText = (sheetVal % 1 == 0)
              ? sheetVal.toInt().toString()
              : sheetVal.toStringAsFixed(2);
          if (_sheetPriceController.text != newText) {
            _sheetPriceController.value = TextEditingValue(
              text: newText,
              selection: TextSelection.collapsed(offset: newText.length),
            );
          }
        }
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  @override
  void dispose() {
    _nameFocusNode.dispose();
    _placementFocusNode.dispose();
    _unitPriceFocusNode.dispose();
    _sheetPriceFocusNode.dispose();
    _minStockFocusNode.dispose();
    _unitsPerSheetFocusNode.dispose();
    _nameController.dispose();
    _placementController.dispose();
    _unitPriceController.dispose();
    _sheetPriceController.dispose();
    _minStockController.dispose();
    _unitsPerSheetController.dispose();
    _hsnFocusNode.dispose();
    _gstFocusNode.dispose();
    _hsnController.dispose();
    _gstController.dispose();
    _discountFocusNode.dispose();
    _discountController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final placement = _placementController.text.trim();
    final price = double.parse(_unitPriceController.text.trim());
    final minStock = double.parse(_minStockController.text.trim());
    final ups =
        int.tryParse(_unitsPerSheetController.text.trim()) ??
        widget.item.medicine.unitsPerSheet;


    setState(() => _isSaving = true);

    try {
      final db = ref.read(databaseProvider);

      final isIdentityUnchanged =
          normalizeMedicineName(name) ==
              normalizeMedicineName(widget.item.medicine.name);

      if (!isIdentityUnchanged) {
        // Check if another active profile already has this new identity (§9)
        final existing = await db.findMedicineByIdentity(
          name,
          null,
          null,
          widget.item.medicine.id,
        );
        if (existing != null && existing.id != widget.item.medicine.id) {
          setState(() => _isSaving = false);
          _showEditDuplicateFoundDialog(existing);
          return;
        }
      }

      // Compute exact changed fields summary (§6)
      final List<String> changes = [];
      if (name != widget.item.medicine.name) {
        changes.add('Name: ${widget.item.medicine.name} → $name');
      }
      if (placement != widget.item.medicine.placement) {
        final oldP = widget.item.medicine.placement.trim().isNotEmpty
            ? widget.item.medicine.placement.trim()
            : '-';
        final newP = placement.isNotEmpty ? placement : '-';
        changes.add('Placement: $oldP → $newP');
      }
      if (price != widget.item.medicine.sellingPrice) {
        changes.add(
          'Selling Price: ₹${widget.item.medicine.sellingPrice.toStringAsFixed(2)} → ₹${price.toStringAsFixed(2)}',
        );
      }
      if (minStock != widget.item.medicine.minStockThreshold) {
        changes.add(
          'Min Stock: ${widget.item.medicine.minStockThreshold.toInt()} → ${minStock.toInt()} units',
        );
      }
      if (_soldAs != widget.item.medicine.soldAs) {
        changes.add(
          'Sold As: ${widget.item.medicine.soldAs == "sheets" ? "Sheets / Tablets" : "Single Item"} → ${_soldAs == "sheets" ? "Sheets / Tablets" : "Single Item"}',
        );
      }
      if (_soldAs == 'sheets' && ups != widget.item.medicine.unitsPerSheet) {
        changes.add(
          'Units Per Sheet: ${widget.item.medicine.unitsPerSheet} → $ups',
        );
      }
      final editedHsn = _hsnController.text.trim();
      if (editedHsn != (widget.item.medicine.hsnCode ?? '')) {
        changes.add(
          'HSN Code: ${widget.item.medicine.hsnCode ?? "-"} → ${editedHsn.isEmpty ? "-" : editedHsn}',
        );
      }
      final editedGst = double.tryParse(_gstController.text.trim());
      if (editedGst != widget.item.medicine.gstPercentage) {
        changes.add(
          'GST: ${widget.item.medicine.gstPercentage != null ? "${widget.item.medicine.gstPercentage}%" : "-"} → ${editedGst != null ? "$editedGst%" : "-"}',
        );
      }
      if (_isPrescriptionRequired != widget.item.medicine.isPrescriptionRequired) {
        changes.add(
          'Prescription Required: ${widget.item.medicine.isPrescriptionRequired ? "YES" : "NO"} → ${_isPrescriptionRequired ? "YES" : "NO"}',
        );
      }
      final discount =
          double.tryParse(_discountController.text.trim()) ?? 0.0;
      if (discount != widget.item.medicine.discountPercent) {
        changes.add(
          'Discount: ${widget.item.medicine.discountPercent}% → $discount%',
        );
      }

      // Update medicine master details only (never overwrites inventoryQuantity or absent columns!)
      await db.updateMedicine(
        MedicinesCompanion(
          id: Value(widget.item.medicine.id),
          name: Value(name),
          strength: const Value(''),
          company: const Value(''),
          placement: Value(placement),
          soldAs: Value(_soldAs),
          unitsPerSheet: Value(ups > 0 ? ups : 1),
          sellingPrice: Value(price),
          minStockThreshold: Value(minStock),
          discountPercent: Value(discount.clamp(0.0, 100.0)),
          hsnCode: Value(editedHsn.isEmpty ? null : editedHsn),
          gstPercentage: Value(editedGst),
          isPrescriptionRequired: Value(_isPrescriptionRequired),
          hasEverBeenStocked: const Value(true),
          updatedAt: Value(DateTime.now()),
        ),
      );

      HapticFeedback.heavyImpact();

      if (mounted) {
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.pop(context);
        await Future.delayed(const Duration(milliseconds: 150));
        if (mounted) {
          // Show polished success overlay with green checkmark (§5, §6, §7)
          await showOperationSuccessDialog(
            context: context,
            title: 'Profile Updated',
            subtitle: name,
            changes: changes.isNotEmpty ? changes : ['Profile details saved'],
            isDestructive: false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        if (e is MedicineDuplicateException) {
          _showEditDuplicateFoundDialog(e.existing);
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showEditDuplicateFoundDialog(Medicine existing) {
    HapticFeedback.heavyImpact();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        backgroundColor: AppColors.surface,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: AppColors.errorBg,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                LucideIcons.alertTriangle,
                color: AppColors.error,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Medicine Profile Already Exists',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  color: AppColors.error,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A medicine profile with this exact name already exists in Medicine Storage.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• Name: ${existing.name}',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Each medicine must have a unique identity (Medicine Name). Please adjust the medicine name to distinguish this medicine.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            child: Text(
              'OK',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    return _ModalSheetKeyboardPadding(
      child: RepaintBoundary(
        child: Container(
          padding: EdgeInsets.only(
            top: 20,
            left: 20,
            right: 20,
            bottom: math.max(navBottom, 16.0),
          ),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                  const SizedBox(height: 12),
                  // Heading with helper text removed (§1) and explicit Close button (§4)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Edit Medicine Profile',
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('btn_close_edit_medicine'),
                        icon: const Icon(LucideIcons.x, size: 22),
                        color: AppColors.textSecondary,
                        splashRadius: 20,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        tooltip: 'Close',
                        onPressed: () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  TextFormField(
                    controller: _nameController,
                    focusNode: _nameFocusNode,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Medicine Name *',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                  const SizedBox(height: 12),



                  TextFormField(
                    controller: _placementController,
                    focusNode: _placementFocusNode,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      labelText: 'Placement (Rack / Shelf / Drawer) — Optional',
                      hintText: 'e.g. Rack A3, Shelf B2',
                      prefixIcon: Icon(LucideIcons.mapPin, size: 16),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (_soldAs == 'sheets') ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_edit_med_unit_price'),
                            controller: _unitPriceController,
                            focusNode: _unitPriceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Unit Price *',
                              prefixText: '₹ ',
                              suffixText: '/ unit',
                            ),
                            onChanged: (_) => _syncSheetFromUnit(),
                            validator: (v) {
                              final parsed = double.tryParse(v ?? '');
                              if (parsed == null || parsed <= 0) {
                                return 'Invalid price';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_edit_med_sheet_price'),
                            controller: _sheetPriceController,
                            focusNode: _sheetPriceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Sheet Price *',
                              prefixText: '₹ ',
                              suffixText: '/ sheet',
                            ),
                            onChanged: (_) => _syncUnitFromSheet(),
                            validator: (v) {
                              if (_soldAs == 'sheets') {
                                final parsed = double.tryParse(v ?? '');
                                if (parsed == null || parsed <= 0) {
                                  return 'Invalid price';
                                }
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _minStockController,
                      focusNode: _minStockFocusNode,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Minimum Stock *',
                        suffixText: 'units',
                      ),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Minimum stock is required';
                        }
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed < 0) {
                          return 'Enter a valid minimum stock';
                        }
                        return null;
                      },
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_edit_med_unit_price'),
                            controller: _unitPriceController,
                            focusNode: _unitPriceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Unit Price *',
                              prefixText: '₹ ',
                              suffixText: '/ unit',
                            ),
                            validator: (v) {
                              final parsed = double.tryParse(v ?? '');
                              if (parsed == null || parsed <= 0) {
                                return 'Invalid price';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _minStockController,
                            focusNode: _minStockFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Minimum Stock *',
                              suffixText: 'units',
                            ),
                            validator: (val) {
                              if (val == null || val.trim().isEmpty) {
                                return 'Minimum stock is required';
                              }
                              final parsed = double.tryParse(val.trim());
                              if (parsed == null || parsed < 0) {
                                return 'Enter a valid minimum stock';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),

                  // Medicine Discount (%)
                  TextFormField(
                    key: const Key('input_edit_med_discount'),
                    controller: _discountController,
                    focusNode: _discountFocusNode,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Medicine Discount (%)',
                      hintText: '0.0',
                      prefixIcon: Icon(LucideIcons.percent, size: 16),
                      suffixText: '%',
                    ),
                    validator: (v) {
                      if (v != null && v.trim().isNotEmpty) {
                        final parsed = double.tryParse(v.trim());
                        if (parsed == null || parsed < 0 || parsed > 100) {
                          return 'Enter a discount between 0% and 100%';
                        }
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),

                  // SOLD AS SELECTOR (§2.A)
                  Text(
                    'Sold As *',
                    style: GoogleFonts.outfit(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _SoldAsSelectableCard(
                          title: 'SHEETS / TABLETS',
                          icon: LucideIcons.layers,
                          isSelected: _soldAs == 'sheets',
                          onTap: () {
                            if (_soldAs != 'sheets') {
                              setState(() {
                                _soldAs = 'sheets';
                                _syncSheetFromUnit();
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _SoldAsSelectableCard(
                          title: 'Single Item',
                          icon: LucideIcons.pill,
                          isSelected: _soldAs == 'units',
                          onTap: () {
                            if (_soldAs != 'units') {
                              setState(() {
                                _soldAs = 'units';
                                _sheetPriceController.clear();
                              });
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // UNITS PER SHEET (ONLY WHEN Sheets / Tablets §2.B, §2.C)
                  if (_soldAs == 'sheets') ...[
                    TextFormField(
                      controller: _unitsPerSheetController,
                      focusNode: _unitsPerSheetFocusNode,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Units Per Sheet *',
                        helperText: 'e.g. 10 tablets/capsules per sheet',
                      ),
                      validator: (v) {
                        if (_soldAs != 'sheets') return null;
                        final n = int.tryParse(v ?? '');
                        if (n == null || n < 1) return 'Must be >= 1';
                        return null;
                      },
                      onChanged: (_) {
                        _syncOnUnitsPerSheetChanged();
                      },
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    const SizedBox(height: 4),
                  ],

                  // -------------------------------------------------------------
                  // HSN CODE & GST PERCENTAGE (OPTIONAL §4, §5)
                  // -------------------------------------------------------------
                  Container(
                    padding: const EdgeInsets.all(14),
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
                              LucideIcons.receipt,
                              size: 16,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tax & Compliance Details (Optional)',
                                style: GoogleFonts.outfit(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // HSN Code Field with Google Search Trigger
                        TextFormField(
                          controller: _hsnController,
                          focusNode: _hsnFocusNode,
                          keyboardType: TextInputType.text,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: 'HSN Code — Optional',
                            hintText: 'e.g. 3004 90 69',
                            prefixIcon: const Icon(LucideIcons.fileText, size: 16),
                            suffixIcon: IconButton(
                              icon: const Icon(LucideIcons.search, size: 18),
                              color: AppColors.primary,
                              tooltip: 'Search HSN & GST on Google',
                              onPressed: () {
                                HsnSearchService.performHsnGstLookup(
                                  context: context,
                                  name: _nameController.text,
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // GST Percentage Field — Manual Numeric Entry (Predefined fixed chips removed)
                        TextFormField(
                          controller: _gstController,
                          focusNode: _gstFocusNode,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'GST Percentage (%) — Optional',
                            hintText: 'Enter GST % (e.g. 5, 12, 18)',
                            prefixIcon: Icon(LucideIcons.percent, size: 16),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 12),

                        // Prescription Required / H1 Flag (§4)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          _isPrescriptionRequired
                                              ? LucideIcons.fileWarning
                                              : LucideIcons.fileCheck,
                                          size: 16,
                                          color: _isPrescriptionRequired
                                              ? AppColors.warning
                                              : AppColors.primary,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Prescription Required',
                                            style: GoogleFonts.outfit(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Classify as Schedule H / H1 prescription medicine',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ChoiceChip(
                                    key: const Key('edit_prescription_required_yes_chip'),
                                    label: const Text('YES'),
                                    selected: _isPrescriptionRequired,
                                    onSelected: (val) {
                                      if (val) setState(() => _isPrescriptionRequired = true);
                                    },
                                    selectedColor: AppColors.warning,
                                    labelStyle: TextStyle(
                                      color: _isPrescriptionRequired
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  const SizedBox(width: 6),
                                  ChoiceChip(
                                    key: const Key('edit_prescription_required_no_chip'),
                                    label: const Text('NO'),
                                    selected: !_isPrescriptionRequired,
                                    onSelected: (val) {
                                      if (val) setState(() => _isPrescriptionRequired = false);
                                    },
                                    selectedColor: AppColors.primary,
                                    labelStyle: TextStyle(
                                      color: !_isPrescriptionRequired
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // -------------------------------------------------------------
                  // CURRENT STOCK DISPLAY (READ-ONLY IN EDIT PROFILE §12)
                  // -------------------------------------------------------------
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: const Icon(
                            LucideIcons.boxes,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Current Stock: ${_batches.isNotEmpty ? "${_batches.fold<double>(0.0, (s, b) => s + b.quantity).toInt()} units" : widget.item.formattedStockDisplay}',
                                style: GoogleFonts.outfit(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Edit individual batch prices, quantities, batch numbers & expiry dates below.',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // -------------------------------------------------------------
                  // BATCHES SECTION (VIEW & EDIT BATCHES INSIDE EDIT PROFILE)
                  // -------------------------------------------------------------
                  Container(
                    key: const Key('edit_profile_batches_section'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border),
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
                                  LucideIcons.layers,
                                  size: 16,
                                  color: AppColors.primaryDark,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Batches (${_batches.length})',
                                  style: GoogleFonts.outfit(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            if (_isLoadingBatches)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_batches.isEmpty && !_isLoadingBatches)
                          Text(
                            'No batches recorded for this medicine yet.',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          )
                        else
                          ..._batches.map((batch) {
                            final ups = (_soldAs != 'units' &&
                                    (int.tryParse(_unitsPerSheetController.text.trim()) ??
                                            widget.item.medicine.unitsPerSheet) >
                                        1)
                                ? (int.tryParse(_unitsPerSheetController.text.trim()) ??
                                    widget.item.medicine.unitsPerSheet)
                                : 1;
                            final isSheets = _soldAs != 'units' && ups > 1;
                            final sheetPrice = batch.purchasePrice * ups;
                            final isExpired = IndianDateFormatter.isBatchExpired(
                              batch.expiryDate,
                            );
                            final isExpiringSoon = !isExpired &&
                                IndianDateFormatter.isBatchExpiringSoon(
                                  batch.expiryDate,
                                  batch.reminderDays,
                                );
                            final costLabel = isSheets
                                ? 'Sheet: ₹${sheetPrice.toStringAsFixed(2)} • Unit: ₹${batch.purchasePrice.toStringAsFixed(2)}'
                                : 'Unit: ₹${batch.purchasePrice.toStringAsFixed(2)}';

                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(AppRadii.sm),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              batch.batchNumber,
                                              style: GoogleFonts.outfit(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            if (isExpired)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 5,
                                                  vertical: 1,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.expiredBg,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'EXPIRED',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppColors.expired,
                                                  ),
                                                ),
                                              )
                                            else if (isExpiringSoon)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 5,
                                                  vertical: 1,
                                                ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      AppColors.expiringSoonBg,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'EXPIRING SOON',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w800,
                                                    color:
                                                        AppColors.expiringSoon,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Exp: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)} • Stock: ${batch.quantity.toInt()} units\n$costLabel',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    key: ValueKey(
                                      'btn_edit_profile_batch_${batch.id}',
                                    ),
                                    icon: const Icon(
                                      LucideIcons.edit2,
                                      size: 16,
                                      color: AppColors.primaryDark,
                                    ),
                                    tooltip: 'Edit Batch Details',
                                    onPressed: () =>
                                        _handleEditBatchFromProfile(batch),
                                  ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _isSaving ? null : _handleSave,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.primary,
                      ),
                      child: _isSaving
                          ? const CircularProgressIndicator(color: Colors.white)
                          : Text(
                              'SAVE CHANGES & UPDATE PROFILE',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// ADD STOCK CONFIRMATION DIALOG (§13, §15)
// -------------------------------------------------------------

class AddStockConfirmationDialog extends StatefulWidget {
  final String medicineName;
  final String? medicineStrength;
  final String addingDisplay;
  final String? batchDisplay;
  final double currentQuantity;
  final double addingUnits;
  final double newQuantity;
  final Future<void> Function() onConfirm;

  const AddStockConfirmationDialog({
    super.key,
    required this.medicineName,
    this.medicineStrength,
    required this.addingDisplay,
    this.batchDisplay,
    required this.currentQuantity,
    required this.addingUnits,
    required this.newQuantity,
    required this.onConfirm,
  });

  @override
  State<AddStockConfirmationDialog> createState() =>
      _AddStockConfirmationDialogState();
}

class _AddStockConfirmationDialogState
    extends State<AddStockConfirmationDialog> {
  bool _isConfirming = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: AppColors.surface,
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: const Icon(
              LucideIcons.packagePlus,
              color: AppColors.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Confirm Stock Addition',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Medicine Detail Card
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
                  Text(
                    'Medicine:',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    combineMedicineNameAndStrength(
                      widget.medicineName,
                      widget.medicineStrength,
                    ),
                    style: GoogleFonts.outfit(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Quantity breakdown grid
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                children: [
                  _buildQuantityRow(
                    'Adding:',
                    widget.addingDisplay,
                    isHighlight: true,
                  ),
                  if (widget.batchDisplay != null) ...[
                    const SizedBox(height: 6),
                    _buildQuantityRow(
                      'Assigned Batch:',
                      widget.batchDisplay!,
                      isHighlight: false,
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(height: 1),
                  ),
                  _buildQuantityRow(
                    'Current quantity:',
                    '${widget.currentQuantity.toInt()} units',
                  ),
                  const SizedBox(height: 6),
                  _buildQuantityRow(
                    'New quantity:',
                    '${widget.newQuantity.toInt()} units',
                    isBold: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          onPressed: _isConfirming ? null : () => Navigator.pop(context, false),
          child: Text(
            'CANCEL',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _isConfirming
              ? null
              : () async {
                  setState(() => _isConfirming = true);
                  try {
                    await widget.onConfirm();
                    if (context.mounted) {
                      Navigator.pop(context, true);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      setState(() => _isConfirming = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Error: $e'),
                          backgroundColor: AppColors.error,
                        ),
                      );
                    }
                  }
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            elevation: 0,
          ),
          child: _isConfirming
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  'CONFIRM',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildQuantityRow(
    String label,
    String value, {
    bool isHighlight = false,
    bool isBold = false,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isNarrowOrLong =
        (value.length > 20) ||
        (label.length + value.length > 20) ||
        (screenWidth < 360 && (value.length > 10 || label.length > 12));

    if (isNarrowOrLong) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight
                  ? AppColors.primaryDark
                  : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              value,
              textAlign: TextAlign.end,
              softWrap: true,
              style: GoogleFonts.outfit(
                fontSize: isBold ? 16 : 14,
                fontWeight: isBold || isHighlight
                    ? FontWeight.w800
                    : FontWeight.w600,
                color: isHighlight
                    ? AppColors.primaryDark
                    : AppColors.textPrimary,
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          flex: 0,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight
                  ? AppColors.primaryDark
                  : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            softWrap: true,
            style: GoogleFonts.outfit(
              fontSize: isBold ? 16 : 14,
              fontWeight: isBold || isHighlight
                  ? FontWeight.w800
                  : FontWeight.w600,
              color: isHighlight
                  ? AppColors.primaryDark
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------
// ADD STOCK ANIMATED SUCCESS DIALOG (§14)
// -------------------------------------------------------------

class _AddStockSuccessDialog extends StatefulWidget {
  final String medicineName;
  final double addedUnits;
  final double previousQuantity;
  final double newQuantity;
  final VoidCallback onDone;

  const _AddStockSuccessDialog({
    required this.medicineName,
    required this.addedUnits,
    required this.previousQuantity,
    required this.newQuantity,
    required this.onDone,
  });

  @override
  State<_AddStockSuccessDialog> createState() => _AddStockSuccessDialogState();
}

class _AddStockSuccessDialogState extends State<_AddStockSuccessDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _checkAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _scaleAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.7, curve: Curves.elasticOut),
    );
    _checkAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.3, 1.0, curve: Curves.easeOutCubic),
    );
    _controller.forward();
    HapticFeedback.mediumImpact();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Smooth animated green checkmark
            ScaleTransition(
              scale: _scaleAnimation,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: AppColors.success,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.success.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: FadeTransition(
                  opacity: _checkAnimation,
                  child: const Icon(
                    LucideIcons.check,
                    color: Colors.white,
                    size: 38,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Title
            Text(
              'Stock Added',
              style: GoogleFonts.outfit(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),

            // Subtitle
            Text(
              '${widget.addedUnits.toInt()} units added successfully.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),

            // Previous quantity -> New quantity display card (§14)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Column(
                    children: [
                      Text(
                        'Previous',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.previousQuantity.toInt()} units',
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Icon(
                      LucideIcons.arrowRight,
                      size: 20,
                      color: AppColors.primary,
                    ),
                  ),
                  Column(
                    children: [
                      Text(
                        'New Quantity',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.newQuantity.toInt()} units',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppColors.success,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // DONE button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onDone();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  'DONE',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// ADD QUANTITY BATCH ASSIGNMENT BOTTOM SHEET (§2, §3, §5, §6)
// -------------------------------------------------------------

class _AddQtyBatchAssignmentSheet extends StatefulWidget {
  final Medicine medicine;

  const _AddQtyBatchAssignmentSheet({
    required this.medicine,
  });

  @override
  State<_AddQtyBatchAssignmentSheet> createState() =>
      _AddQtyBatchAssignmentSheetState();
}

class _AddQtyBatchAssignmentSheetState
    extends State<_AddQtyBatchAssignmentSheet> {
  late final TextEditingController _batchNumberController;
  DateTime? _expiryDate;
  int _reminderMonths = 3;
  String? _batchError;
  String? _expiryError;

  @override
  void initState() {
    super.initState();
    _batchNumberController = TextEditingController();
    _reminderMonths = 3;
  }

  @override
  void dispose() {
    _batchNumberController.dispose();
    super.dispose();
  }

  void _handleSave() {
    final batchNum = _batchNumberController.text.trim();
    if (batchNum.isEmpty) {
      setState(() => _batchError = 'Please enter a batch number.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a batch number.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_expiryDate == null) {
      setState(() => _expiryError = 'Please select an expiry date.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select an expiry date.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_expiryDate!.isBefore(DateTime.now())) {
      setState(() => _expiryError = 'Expiry date needs to be valid.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Expiry date needs to be valid.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    Navigator.pop(
      context,
      StagedBatch(
        batchNumber: batchNum,
        expiryDate: _expiryDate!,
        reminderMonths: _reminderMonths,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;

    return _ModalSheetKeyboardPadding(
      child: RepaintBoundary(
        child: Container(
          padding: EdgeInsets.only(
            top: 20,
            left: 20,
            right: 20,
            bottom: math.max(navBottom, 16.0),
          ),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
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
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      child: const Icon(
                        LucideIcons.packagePlus,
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
                            'Add Batch Number',
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${widget.medicine.name} • ID: #${widget.medicine.id}',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(LucideIcons.x, size: 20),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Batch Number Input (no autofocus to avoid automatically opening keyboard)
                TextFormField(
                  key: const Key('add_qty_batch_input'),
                  controller: _batchNumberController,
                  autofocus: false,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'Batch Number *',
                    hintText: 'e.g. BATCH-001',
                    prefixIcon: const Icon(LucideIcons.hash, size: 16),
                    errorText: _batchError,
                  ),
                  onChanged: (_) {
                    if (_batchError != null) setState(() => _batchError = null);
                  },
                ),
                const SizedBox(height: 12),

                // Expiry Date Selection (MM/YYYY input with auto-slash mask & calendar picker)
                ExpiryMonthYearInputField(
                  key: const Key('add_qty_expiry_input'),
                  pickerKey: const Key('add_qty_expiry_picker_btn'),
                  initialDate: _expiryDate,
                  errorText: _expiryError,
                  onDateChanged: (picked) {
                    setState(() {
                      _expiryDate = picked;
                      _expiryError = null;
                    });
                  },
                ),
                const SizedBox(height: 14),

                // Expiry Reminder Chips
                Text(
                  'Expiry Reminder',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [1, 2, 3, 6, 12].map((m) {
                    final isSelected = _reminderMonths == m;
                    return ChoiceChip(
                      label: Text(
                        '$m ${m == 1 ? "Mo" : "Mos"}',
                        style: TextStyle(
                          color: isSelected
                              ? Colors.white
                              : AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      ),
                      selected: isSelected,
                      onSelected: (s) =>
                          s ? setState(() => _reminderMonths = m) : null,
                      selectedColor: AppColors.primary,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('save_batch_assignment_btn'),
                    onPressed: _handleSave,
                    icon: const Icon(LucideIcons.check, size: 16),
                    label: Text(
                      'Assign Batch',
                      style: GoogleFonts.outfit(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// DIRECT ADD QUANTITY MODAL SHEET (§8, §9, §10, §13, §14, §15)
// -------------------------------------------------------------

class _AddQuantityModalSheet extends ConsumerStatefulWidget {
  final MedicineWithStock item;

  const _AddQuantityModalSheet({required this.item});

  @override
  ConsumerState<_AddQuantityModalSheet> createState() =>
      _AddQuantityModalSheetState();
}

class _AddQuantityModalSheetState
    extends ConsumerState<_AddQuantityModalSheet> {
  final _sheetsController = TextEditingController();
  final _unitsController = TextEditingController();
  final _batchNumberController = TextEditingController();
  final _expiryController = TextEditingController();
  final _costController = TextEditingController();
  final _sheetCostController = TextEditingController();
  final _batchFocusNode = FocusNode();
  bool _isSyncingCost = false;

  List<MedicineBatch> _existingBatches = [];
  MedicineBatch? _selectedExistingBatch;
  DateTime? _expiryDate;
  int _reminderMonths = 3;

  String? _quantityError;
  String? _batchError;
  String? _expiryError;
  String? _costError;

  bool _batchesRefreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _reminderMonths = 3;
    _existingBatches = List<MedicineBatch>.from(widget.item.batches);
    _batchFocusNode.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_batchesRefreshScheduled) {
      _batchesRefreshScheduled = true;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.status == AnimationStatus.completed) {
        _loadExistingBatches();
      } else {
        void onStatus(AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            anim.removeStatusListener(onStatus);
            if (mounted) _loadExistingBatches();
          }
        }
        anim.addStatusListener(onStatus);
      }
    }
  }

  bool _sameBatches(List<MedicineBatch> a, List<MedicineBatch> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].batchNumber != b[i].batchNumber ||
          a[i].quantity != b[i].quantity ||
          a[i].expiryDate != b[i].expiryDate ||
          a[i].purchasePrice != b[i].purchasePrice) {
        return false;
      }
    }
    return true;
  }

  Future<void> _loadExistingBatches() async {
    try {
      final db = ref.read(databaseProvider);
      final rows = await db.getBatchesForMedicine(widget.item.medicine.id);
      if (mounted && !_sameBatches(_existingBatches, rows)) {
        setState(() {
          _existingBatches = rows;
        });
      }
    } catch (_) {}
  }

  List<MedicineBatch> get _matchingBatches {
    final query = _batchNumberController.text.trim().toLowerCase();
    if (_existingBatches.isEmpty) return const [];
    if (_selectedExistingBatch != null &&
        query == _selectedExistingBatch!.batchNumber.trim().toLowerCase()) {
      return const [];
    }
    if (query.isEmpty) {
      return _batchFocusNode.hasFocus
          ? _existingBatches.take(5).toList()
          : const [];
    }
    return _existingBatches
        .where((b) => b.batchNumber.toLowerCase().contains(query))
        .take(6)
        .toList();
  }

  void _selectExistingBatch(MedicineBatch batch) {
    final formattedExpiry = IndianDateFormatter.formatMonthYear(batch.expiryDate);
    setState(() {
      _selectedExistingBatch = batch;
      _batchNumberController.text = batch.batchNumber;
      _batchNumberController.selection = TextSelection.collapsed(
        offset: batch.batchNumber.length,
      );
      _expiryDate = batch.expiryDate;
      _expiryController.text = formattedExpiry;
      _batchError = null;
      _expiryError = null;

      final months = (batch.reminderDays / 30).round();
      if (const [1, 2, 3, 6, 12].contains(months)) {
        _reminderMonths = months;
      }

      if (_costController.text.trim().isEmpty && batch.purchasePrice > 0) {
        final unitPrice = batch.purchasePrice;
        final formattedUnit = unitPrice % 1 == 0
            ? unitPrice.toInt().toString()
            : unitPrice.toStringAsFixed(2);
        _costController.text = formattedUnit;
        _onUnitCostChanged(formattedUnit);
      }
    });
    _batchFocusNode.unfocus();
  }

  @override
  void dispose() {
    _sheetsController.dispose();
    _unitsController.dispose();
    _batchNumberController.dispose();
    _expiryController.dispose();
    _costController.dispose();
    _sheetCostController.dispose();
    _batchFocusNode.dispose();
    super.dispose();
  }

  void _onSheetCostChanged(String v) {
    if (_isSyncingCost) return;
    final med = widget.item.medicine;
    final ups = (med.soldAs != 'units' && med.unitsPerSheet > 1)
        ? med.unitsPerSheet
        : 1;
    final sheetVal = double.tryParse(v.trim());
    _isSyncingCost = true;
    if (sheetVal != null && sheetVal >= 0) {
      final unitVal = sheetVal / ups;
      _costController.text = (unitVal % 1 == 0)
          ? unitVal.toInt().toString()
          : unitVal.toStringAsFixed(2);
    } else if (v.trim().isEmpty) {
      _costController.text = '';
    }
    _isSyncingCost = false;
    if (_costError != null) setState(() => _costError = null);
    setState(() {});
  }

  void _onUnitCostChanged(String v) {
    if (_isSyncingCost) return;
    final med = widget.item.medicine;
    final ups = (med.soldAs != 'units' && med.unitsPerSheet > 1)
        ? med.unitsPerSheet
        : 1;
    final unitVal = double.tryParse(v.trim());
    _isSyncingCost = true;
    if (unitVal != null && unitVal >= 0) {
      final sheetVal = unitVal * ups;
      _sheetCostController.text = (sheetVal % 1 == 0)
          ? sheetVal.toInt().toString()
          : sheetVal.toStringAsFixed(2);
    } else if (v.trim().isEmpty) {
      _sheetCostController.text = '';
    }
    _isSyncingCost = false;
    if (_costError != null) setState(() => _costError = null);
    setState(() {});
  }

  int get _calculatedEquivalentUnits {
    final med = widget.item.medicine;
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final sheets = int.tryParse(_sheetsController.text.trim()) ?? 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;
    if (isSheetsSupported) {
      return (sheets * med.unitsPerSheet) + units;
    }
    return units;
  }

  Future<void> _handleSave() async {
    final addedUnits = _calculatedEquivalentUnits;
    final batchNum = _batchNumberController.text.trim();
    final cost = double.tryParse(_costController.text.trim()) ?? 0.0;

    setState(() {
      _quantityError = addedUnits <= 0
          ? 'Please enter a valid stock quantity (sheets and/or units).'
          : null;
      _batchError = batchNum.isEmpty
          ? 'Batch Number is mandatory when adding stock in PharmaPro Plus.'
          : null;
      _expiryError = _expiryDate == null
          ? 'Expiry Date is mandatory. Please select an expiry date.'
          : (_expiryDate!.isBefore(DateTime.now())
              ? 'Expiry date needs to be valid.'
              : null);
      _costError = cost <= 0
          ? 'Batch/Medicine Cost is mandatory and must be greater than ₹0.'
          : null;
    });

    if (_quantityError != null ||
        _batchError != null ||
        _expiryError != null ||
        _costError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _quantityError ??
                _batchError ??
                _expiryError ??
                _costError!,
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final med = widget.item.medicine;
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final sheets = int.tryParse(_sheetsController.text.trim()) ?? 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;
    final currentStock = widget.item.totalStock;
    final newStock = currentStock + addedUnits;

    final String addingDisplay;
    if (isSheetsSupported) {
      if (sheets > 0 && units > 0) {
        addingDisplay = '$sheets sheets + $units units ($addedUnits total units)';
      } else if (sheets > 0) {
        addingDisplay = '$sheets sheets ($addedUnits units)';
      } else {
        addingDisplay = '$units units';
      }
    } else {
      addingDisplay = '$addedUnits units';
    }

    final batchDisplay =
        '$batchNum • Exp: ${IndianDateFormatter.formatMonthYear(_expiryDate!)} • Cost: ₹${cost.toStringAsFixed(2)}';

    // 1. Show Confirmation Popup before finalizing
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AddStockConfirmationDialog(
        medicineName: widget.item.medicine.name,
        addingDisplay: addingDisplay,
        batchDisplay: batchDisplay,
        currentQuantity: currentStock,
        addingUnits: addedUnits.toDouble(),
        newQuantity: newStock,
        onConfirm: () async {
          final db = ref.read(databaseProvider);
          await db.addQuantityToExistingMedicine(
            medicineId: widget.item.medicine.id,
            quantity: addedUnits.toDouble(),
            isSheets: false, // directly in base units
            batchNumber: batchNum,
            expiryDate: _expiryDate,
            reminderDays: _reminderMonths * 30,
            purchasePrice: cost,
          );
          HapticFeedback.heavyImpact();
        },
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    final rootContext = Navigator.of(context, rootNavigator: true).context;

    // Pop the Add Quantity modal sheet
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.pop(context);
    await Future.delayed(const Duration(milliseconds: 150));

    // 2. Show animated checkmark success popup
    if (rootContext.mounted) {
      await showDialog<void>(
        context: rootContext,
        barrierDismissible: false,
        builder: (ctx) => _AddStockSuccessDialog(
          medicineName: widget.item.medicine.name,
          addedUnits: addedUnits.toDouble(),
          previousQuantity: currentStock,
          newQuantity: newStock,
          onDone: () {},
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.item.medicine;
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    final totalUnits = _calculatedEquivalentUnits;
    final sheets = int.tryParse(_sheetsController.text.trim()) ?? 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;

    return PopScope(
      canPop: true,
      child: _ModalSheetKeyboardPadding(
        child: RepaintBoundary(
          child: Container(
            padding: EdgeInsets.only(
              top: 20,
              left: 20,
              right: 20,
              bottom: math.max(navBottom, 16.0),
            ),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(24),
                topRight: Radius.circular(24),
              ),
            ),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          LucideIcons.packagePlus,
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
                              'Add Quantity',
                              style: GoogleFonts.outfit(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${med.name} • Stock: ${widget.item.formattedStockDisplay}',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // -------------------------------------------------------------
                  // 1. QUANTITY ENTRY (SHEETS + UNITS) (§9)
                  // -------------------------------------------------------------
                  Text(
                    'Stock Quantity *',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),

                  if (isSheetsSupported) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_add_qty_sheets'),
                            controller: _sheetsController,
                            keyboardType: TextInputType.number,
                            autofocus: false,
                            decoration: InputDecoration(
                              labelText: 'Sheets',
                              hintText: 'e.g. 12',
                              prefixIcon: const Icon(LucideIcons.layers, size: 16),
                              errorText: _quantityError != null ? '' : null,
                            ),
                            onChanged: (_) {
                              if (_quantityError != null) {
                                setState(() => _quantityError = null);
                              }
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_add_qty_units'),
                            controller: _unitsController,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'Single Units',
                              hintText: 'e.g. 1',
                              prefixIcon: const Icon(LucideIcons.pill, size: 16),
                              errorText: _quantityError,
                            ),
                            onChanged: (_) {
                              if (_quantityError != null) {
                                setState(() => _quantityError = null);
                              }
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    TextFormField(
                      key: const Key('input_add_qty_single_units'),
                      controller: _unitsController,
                      keyboardType: TextInputType.number,
                      autofocus: false,
                      decoration: InputDecoration(
                        labelText: 'Units to Add *',
                        hintText: 'e.g. 100',
                        prefixIcon: const Icon(LucideIcons.pill, size: 16),
                        errorText: _quantityError,
                      ),
                      onChanged: (_) {
                        if (_quantityError != null) {
                          setState(() => _quantityError = null);
                        }
                        setState(() {});
                      },
                    ),
                  ],
                  const SizedBox(height: 8),

                  // Calculated equivalent preview container
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isSheetsSupported
                                ? 'Formula: ($sheets × ${med.unitsPerSheet}) + $units'
                                : 'Quantity to Add:',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$totalUnits Total Units',
                          style: GoogleFonts.outfit(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // -------------------------------------------------------------
                  // 2. STRICT BATCH DETAILS (MANDATORY §1, §6, §7)
                  // -------------------------------------------------------------
                  Container(
                    padding: const EdgeInsets.all(14),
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
                              LucideIcons.fileCheck2,
                              size: 16,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Strict Batch Details (Mandatory)',
                                style: GoogleFonts.outfit(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Batch Number Field with Live Matching Batch Suggestions
                        TextFormField(
                          key: const Key('input_add_stock_batch_number'),
                          controller: _batchNumberController,
                          focusNode: _batchFocusNode,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: 'Enter Batch Number *',
                            hintText: 'e.g. BTH-88210',
                            prefixIcon: const Icon(LucideIcons.barcode, size: 16),
                            errorText: _batchError,
                          ),
                          onChanged: (val) {
                            final trimmed = val.trim().toLowerCase();
                            if (_selectedExistingBatch != null &&
                                trimmed !=
                                    _selectedExistingBatch!.batchNumber
                                        .trim()
                                        .toLowerCase()) {
                              _selectedExistingBatch = null;
                            }
                            if (_batchError != null) {
                              _batchError = null;
                            }
                            setState(() {});
                          },
                        ),
                        if (_selectedExistingBatch != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.checkCircle2,
                                size: 14,
                                color: Color(0xFF16A34A),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Existing batch selected (Exp: ${IndianDateFormatter.formatMonthYear(_selectedExistingBatch!.expiryDate)}) — quantity will be added',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF15803D),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ] else if (_matchingBatches.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Container(
                            key: const Key('add_stock_batch_suggestions'),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(
                                color: AppColors.primary.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    8,
                                    10,
                                    4,
                                  ),
                                  child: Text(
                                    'Available Batches (tap to auto-fill)',
                                    style: GoogleFonts.inter(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                                ..._matchingBatches.map((b) {
                                  return InkWell(
                                    key: ValueKey(
                                      'batch_suggestion_${b.batchNumber}',
                                    ),
                                    onTap: () => _selectExistingBatch(b),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            LucideIcons.packageCheck,
                                            size: 15,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              b.batchNumber,
                                              style: GoogleFonts.outfit(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            'Exp: ${IndianDateFormatter.formatMonthYear(b.expiryDate)} • ${b.quantity.toInt()} u',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                        ] else if (_batchNumberController.text.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'New batch — will be created on save',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),

                        // Expiry Date Picker (Mandatory, Auto-filled when existing batch selected)
                        ExpiryMonthYearInputField(
                          key: const Key('add_stock_expiry_input'),
                          pickerKey: const Key('picker_add_stock_expiry_date'),
                          controller: _expiryController,
                          initialDate: _expiryDate,
                          errorText: _expiryError,
                          onDateChanged: (picked) {
                            setState(() {
                              _expiryDate = picked;
                              _expiryError = null;
                            });
                          },
                        ),
                        const SizedBox(height: 14),

                        // Expiry Reminder Duration (Mandatory §7)
                        Text(
                          'Expiry Reminder Alert *',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [1, 2, 3, 6, 12].map((months) {
                            final label =
                                months == 1 ? '1 Month' : '$months Months';
                            final isSelected = _reminderMonths == months;
                            return ChoiceChip(
                              label: Text(label),
                              selected: isSelected,
                              selectedColor: AppColors.primary,
                              labelStyle: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 11.5,
                              ),
                              onSelected: (_) {
                                setState(() => _reminderMonths = months);
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),

                        // Batch Cost (Mandatory §6, §7, Requirement 17: Per Sheet <-> Per Unit)
                        if (isSheetsSupported) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('input_add_stock_batch_cost_sheet'),
                                  controller: _sheetCostController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Rate / Sheet (₹) *',
                                    hintText: 'e.g. 150.00',
                                    prefixIcon: const Icon(
                                      LucideIcons.indianRupee,
                                      size: 15,
                                    ),
                                    errorText: _costError != null ? '' : null,
                                  ),
                                  onChanged: _onSheetCostChanged,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('input_add_stock_batch_cost'),
                                  controller: _costController,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Rate / Unit (₹) *',
                                    hintText: 'e.g. 15.00',
                                    prefixIcon: const Icon(
                                      LucideIcons.indianRupee,
                                      size: 15,
                                    ),
                                    errorText: _costError,
                                  ),
                                  onChanged: _onUnitCostChanged,
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          TextFormField(
                            key: const Key('input_add_stock_batch_cost'),
                            controller: _costController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'Batch Purchase Cost (₹) *',
                              hintText: 'e.g. 150.00',
                              prefixIcon: const Icon(
                                LucideIcons.indianRupee,
                                size: 16,
                              ),
                              errorText: _costError,
                            ),
                            onChanged: _onUnitCostChanged,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // -------------------------------------------------------------
                  // 3. SUBMIT BUTTON (§7)
                  // -------------------------------------------------------------
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('btn_add_stock_to_inventory'),
                      onPressed: _handleSave,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        'ADD STOCK TO INVENTORY',
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// SUBTRACT STOCK CONFIRMATION DIALOG (PHASE 14)
// -------------------------------------------------------------

class SubtractStockConfirmationDialog extends StatefulWidget {
  final String medicineName;
  final String? medicineStrength;
  final String? batchNumber;
  final String subtractingDisplay;
  final double currentQuantity;
  final double subtractingUnits;
  final double remainingQuantity;
  final Future<void> Function() onConfirm;

  const SubtractStockConfirmationDialog({
    super.key,
    required this.medicineName,
    this.medicineStrength,
    this.batchNumber,
    required this.subtractingDisplay,
    required this.currentQuantity,
    required this.subtractingUnits,
    required this.remainingQuantity,
    required this.onConfirm,
  });

  @override
  State<SubtractStockConfirmationDialog> createState() =>
      _SubtractStockConfirmationDialogState();
}

class _SubtractStockConfirmationDialogState
    extends State<SubtractStockConfirmationDialog> {
  bool _isConfirming = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.errorBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              LucideIcons.minusCircle,
              color: AppColors.error,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Confirm Stock Subtraction',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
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
              combineMedicineNameAndStrength(
                widget.medicineName,
                widget.medicineStrength,
              ),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                children: [
                  _buildQuantityRow(
                    'Subtracting:',
                    widget.subtractingDisplay,
                    isHighlight: true,
                  ),
                  if (widget.batchNumber != null) ...[
                    const SizedBox(height: 6),
                    _buildQuantityRow(
                      'Batch:',
                      widget.batchNumber!,
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(height: 1),
                  ),
                  _buildQuantityRow(
                    'Current quantity:',
                    '${widget.currentQuantity.toInt()} units',
                  ),
                  const SizedBox(height: 6),
                  _buildQuantityRow(
                    'Remaining quantity:',
                    '${widget.remainingQuantity.toInt()} units',
                    isBold: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          onPressed: _isConfirming ? null : () => Navigator.pop(context, false),
          child: Text(
            'CANCEL',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _isConfirming
              ? null
              : () async {
                  setState(() => _isConfirming = true);
                  try {
                    await widget.onConfirm();
                    if (context.mounted) {
                      Navigator.pop(context, true);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      setState(() => _isConfirming = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Error: $e'),
                          backgroundColor: AppColors.error,
                        ),
                      );
                    }
                  }
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.error,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            elevation: 0,
          ),
          child: _isConfirming
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  'CONFIRM SUBTRACT',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildQuantityRow(
    String label,
    String value, {
    bool isHighlight = false,
    bool isBold = false,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isNarrowOrLong =
        (value.length > 20) ||
        (label.length + value.length > 20) ||
        (screenWidth < 360 && (value.length > 10 || label.length > 12));

    if (isNarrowOrLong) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight ? AppColors.error : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              value,
              textAlign: TextAlign.end,
              softWrap: true,
              style: GoogleFonts.outfit(
                fontSize: isBold ? 16 : 14,
                fontWeight: isBold || isHighlight
                    ? FontWeight.w800
                    : FontWeight.w600,
                color: isHighlight ? AppColors.error : AppColors.textPrimary,
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          flex: 0,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight ? AppColors.error : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            softWrap: true,
            style: GoogleFonts.outfit(
              fontSize: isBold ? 16 : 14,
              fontWeight: isBold || isHighlight
                  ? FontWeight.w800
                  : FontWeight.w600,
              color: isHighlight ? AppColors.error : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------
// SUBTRACT STOCK ANIMATED SUCCESS DIALOG (PHASE 14)
// -------------------------------------------------------------

class _SubtractStockSuccessDialog extends StatefulWidget {
  final String medicineName;
  final String? batchNumber;
  final double subtractedUnits;
  final double previousQuantity;
  final double newQuantity;
  final VoidCallback onDone;

  const _SubtractStockSuccessDialog({
    required this.medicineName,
    this.batchNumber,
    required this.subtractedUnits,
    required this.previousQuantity,
    required this.newQuantity,
    required this.onDone,
  });

  @override
  State<_SubtractStockSuccessDialog> createState() =>
      _SubtractStockSuccessDialogState();
}

class _SubtractStockSuccessDialogState
    extends State<_SubtractStockSuccessDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _checkAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _scaleAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.7, curve: Curves.elasticOut),
    );
    _checkAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.3, 1.0, curve: Curves.easeOutCubic),
    );
    _controller.forward();
    HapticFeedback.mediumImpact();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Smooth animated red checkmark
            ScaleTransition(
              scale: _scaleAnimation,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: AppColors.error,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.error.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: FadeTransition(
                  opacity: _checkAnimation,
                  child: const Icon(
                    LucideIcons.check,
                    color: Colors.white,
                    size: 38,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Title
            Text(
              'Stock Subtracted',
              style: GoogleFonts.outfit(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),

            // Subtitle
            Text(
              widget.batchNumber != null
                  ? '${widget.subtractedUnits.toInt()} units subtracted from batch ${widget.batchNumber} successfully.'
                  : '${widget.subtractedUnits.toInt()} units subtracted successfully.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),

            // Previous quantity -> New quantity display card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Column(
                    children: [
                      Text(
                        'Previous',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.previousQuantity.toInt()} units',
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Icon(
                      LucideIcons.arrowRight,
                      size: 20,
                      color: AppColors.error,
                    ),
                  ),
                  Column(
                    children: [
                      Text(
                        'Remaining',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.newQuantity.toInt()} units',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: widget.newQuantity <= 0
                              ? AppColors.error
                              : AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // DONE button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onDone();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.error,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  'DONE',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// DIRECT SUBTRACT QUANTITY MODAL SHEET (PHASES 11-14)
// -------------------------------------------------------------

class SubtractQuantityModalSheet extends ConsumerStatefulWidget {
  final MedicineWithStock item;

  const SubtractQuantityModalSheet({super.key, required this.item});

  @override
  ConsumerState<SubtractQuantityModalSheet> createState() =>
      _SubtractQuantityModalSheetState();
}

typedef _SubtractQuantityModalSheet = SubtractQuantityModalSheet;

class _SubtractQuantityModalSheetState
    extends ConsumerState<SubtractQuantityModalSheet> {
  final _sheetsController = TextEditingController();
  final _unitsController = TextEditingController();
  MedicineBatch? _selectedBatch;
  int? _selectedBatchId;
  List<MedicineBatch> _availableBatches = [];
  bool _isLoadingBatches = false;
  bool _batchesRefreshScheduled = false;

  @override
  void initState() {
    super.initState();
    final initialActive =
        widget.item.batches.where((b) => b.quantity > 0).toList();
    _availableBatches = initialActive;
    if (initialActive.length == 1) {
      _selectedBatch = initialActive.first;
      _selectedBatchId = initialActive.first.id;
    }
    _isLoadingBatches = initialActive.isEmpty && widget.item.totalStock > 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_batchesRefreshScheduled) {
      _batchesRefreshScheduled = true;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.status == AnimationStatus.completed) {
        _loadBatches();
      } else {
        void onStatus(AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            anim.removeStatusListener(onStatus);
            if (mounted) _loadBatches();
          }
        }
        anim.addStatusListener(onStatus);
      }
    }
  }

  bool _sameActiveBatches(List<MedicineBatch> a, List<MedicineBatch> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].batchNumber != b[i].batchNumber ||
          a[i].quantity != b[i].quantity ||
          a[i].expiryDate != b[i].expiryDate) {
        return false;
      }
    }
    return true;
  }

  Future<void> _loadBatches() async {
    try {
      final db = ref.read(databaseProvider);
      final batches = await db.getBatchesForMedicine(widget.item.medicine.id);
      final activeBatches = batches.where((b) => b.quantity > 0).toList();
      if (mounted) {
        final changed = !_sameActiveBatches(_availableBatches, activeBatches);
        if (changed || _isLoadingBatches) {
          setState(() {
            _availableBatches = activeBatches;
            if (activeBatches.length == 1) {
              _selectedBatch = activeBatches.first;
              _selectedBatchId = activeBatches.first.id;
            } else if (_selectedBatchId != null) {
              final stillExists = activeBatches
                  .where((b) => b.id == _selectedBatchId)
                  .toList();
              _selectedBatch = stillExists.isNotEmpty ? stillExists.first : null;
              if (_selectedBatch == null) _selectedBatchId = null;
            }
            _isLoadingBatches = false;
          });
        }
      }
    } catch (_) {
      if (mounted && _isLoadingBatches) {
        setState(() => _isLoadingBatches = false);
      }
    }
  }

  @override
  void dispose() {
    _sheetsController.dispose();
    _unitsController.dispose();
    super.dispose();
  }

  int get _calculatedEquivalentUnits {
    final med = widget.item.medicine;
    final isIndividualUnits = med.soldAs == 'units' || med.unitsPerSheet <= 1;
    final isSheetsSupported = !isIndividualUnits;
    final sheets = isSheetsSupported
        ? (int.tryParse(_sheetsController.text.trim()) ?? 0)
        : 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;
    if (isSheetsSupported) {
      return (sheets * med.unitsPerSheet) + units;
    }
    return units;
  }

  Future<void> _handleSave() async {
    final subtractingUnits = _calculatedEquivalentUnits.toDouble();
    if (subtractingUnits <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid quantity to subtract.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_availableBatches.isNotEmpty && _selectedBatch == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select the batch you are subtracting from.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (_selectedBatch != null && subtractingUnits > _selectedBatch!.quantity) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Batch ${_selectedBatch!.batchNumber} only has ${_selectedBatch!.quantity.toInt()} units available in stock.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final currentStock = widget.item.totalStock;
    if (_selectedBatch == null && subtractingUnits > currentStock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You only have ${currentStock.toInt()} units available in stock.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final med = widget.item.medicine;
    final isIndividualUnits = med.soldAs == 'units' || med.unitsPerSheet <= 1;
    final isSheetsSupported = !isIndividualUnits;
    final sheets = isSheetsSupported
        ? (int.tryParse(_sheetsController.text.trim()) ?? 0)
        : 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;
    final remainingStock = math.max(0.0, currentStock - subtractingUnits);
    final batchRemaining = _selectedBatch != null
        ? math.max(0.0, _selectedBatch!.quantity - subtractingUnits)
        : null;

    final String subtractingDisplay;
    if (isSheetsSupported) {
      if (sheets > 0 && units > 0) {
        subtractingDisplay =
            '$sheets sheets + $units units (${subtractingUnits.toInt()} total units)';
      } else if (sheets > 0) {
        subtractingDisplay =
            '$sheets sheets (${subtractingUnits.toInt()} units)';
      } else {
        subtractingDisplay = '$units units';
      }
    } else {
      subtractingDisplay = '${subtractingUnits.toInt()} units';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => SubtractStockConfirmationDialog(
        medicineName: widget.item.medicine.name,
        medicineStrength: widget.item.medicine.strength,
        batchNumber: _selectedBatch?.batchNumber,
        subtractingDisplay: subtractingDisplay,
        currentQuantity: _selectedBatch != null
            ? _selectedBatch!.quantity
            : currentStock,
        subtractingUnits: subtractingUnits,
        remainingQuantity: batchRemaining ?? remainingStock,
        onConfirm: () async {
          final db = ref.read(databaseProvider);
          await db.subtractQuantityFromMedicine(
            medicineId: widget.item.medicine.id,
            quantity: subtractingUnits,
            isSheets: false, // base units directly
            batchId: _selectedBatch?.id,
          );
          HapticFeedback.heavyImpact();
        },
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    final rootContext = Navigator.of(context, rootNavigator: true).context;

    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.pop(context);
    await Future.delayed(const Duration(milliseconds: 150));

    if (rootContext.mounted) {
      await showDialog<void>(
        context: rootContext,
        barrierDismissible: false,
        builder: (ctx) => _SubtractStockSuccessDialog(
          medicineName: widget.item.medicine.name,
          batchNumber: _selectedBatch?.batchNumber,
          subtractedUnits: subtractingUnits,
          previousQuantity: currentStock,
          newQuantity: remainingStock,
          onDone: () {},
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.item.medicine;
    final isIndividualUnits = med.soldAs == 'units' || med.unitsPerSheet <= 1;
    final isSheetsSupported = !isIndividualUnits;
    final currentStock = widget.item.totalStock;
    final subUnits = _calculatedEquivalentUnits;
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    final sheets = isSheetsSupported
        ? (int.tryParse(_sheetsController.text.trim()) ?? 0)
        : 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;

    final hasBatchSelection =
        _availableBatches.isEmpty || _selectedBatch != null;
    final isExceedingBatch =
        _selectedBatch != null && subUnits > _selectedBatch!.quantity;
    final isExceedingTotal =
        _selectedBatch == null && subUnits > currentStock;
    final isExceeding = isExceedingBatch || isExceedingTotal;
    final remainingStock = math.max(0.0, currentStock - subUnits);
    final batchRemaining = _selectedBatch != null
        ? math.max(0.0, _selectedBatch!.quantity - subUnits)
        : null;

    return PopScope(
      canPop: true,
      child: _ModalSheetKeyboardPadding(
        child: RepaintBoundary(
          child: Container(
            padding: EdgeInsets.only(
              top: 20,
              left: 20,
              right: 20,
              bottom: math.max(navBottom, 16.0),
            ),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(24),
                topRight: Radius.circular(24),
              ),
            ),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.errorBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          LucideIcons.minusCircle,
                          color: AppColors.error,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Subtract Quantity',
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${med.name} • Current Stock: ${widget.item.formattedStockDisplay}',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // BATCH SELECTION FOR SUBTRACTION
                  if (_isLoadingBatches) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  ] else if (_availableBatches.isNotEmpty) ...[
                    Text(
                      'Select Batch to Subtract From *',
                      style: GoogleFonts.outfit(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      key: ValueKey('dropdown_select_subtract_batch_$_selectedBatchId'),
                      initialValue: _selectedBatchId,
                      isExpanded: true,
                      decoration: InputDecoration(
                        prefixIcon:
                            const Icon(LucideIcons.packageCheck, size: 18),
                        labelText: 'Batch to Subtract From *',
                        hintText: 'Choose batch...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      items: _availableBatches.map((b) {
                        final expStr =
                            IndianDateFormatter.format(b.expiryDate);
                        final stockStr = isSheetsSupported
                            ? '${b.quantity.toInt()} units (${(b.quantity / med.unitsPerSheet).floor()} sht + ${(b.quantity % med.unitsPerSheet).toInt()} unt)'
                            : '${b.quantity.toInt()} units';
                        return DropdownMenuItem<int>(
                          value: b.id,
                          child: Text(
                            'Batch: ${b.batchNumber} (Exp: $expStr) • Stock: $stockStr',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        setState(() {
                          _selectedBatchId = val;
                          _selectedBatch = _availableBatches
                              .where((b) => b.id == val)
                              .firstOrNull;
                        });
                      },
                    ),
                    const SizedBox(height: 14),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.info,
                            size: 16,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'No specific batch tracked for this medicine. Deducting directly from general inventory stock (${currentStock.toInt()} units).',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  Text(
                    'Stock to Deduct *',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),

                  if (isSheetsSupported) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_sub_qty_sheets'),
                            controller: _sheetsController,
                            keyboardType: TextInputType.number,
                            autofocus: false,
                            decoration: const InputDecoration(
                              labelText: 'Sheets to Subtract',
                              hintText: 'e.g. 5',
                              prefixIcon: Icon(LucideIcons.layers, size: 16),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_sub_qty_units'),
                            controller: _unitsController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Single Units',
                              hintText: 'e.g. 2',
                              prefixIcon: Icon(LucideIcons.pill, size: 16),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    TextFormField(
                      key: const Key('input_sub_qty_single_units'),
                      controller: _unitsController,
                      keyboardType: TextInputType.number,
                      autofocus: false,
                      decoration: const InputDecoration(
                        labelText: 'Units to Subtract *',
                        hintText: 'e.g. 10',
                        prefixIcon: Icon(LucideIcons.pill, size: 16),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 8),

                  // Guidance banner when batch selection is required
                  if (_availableBatches.isNotEmpty &&
                      _selectedBatch == null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: AppColors.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.alertCircle,
                            color: AppColors.warning,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Please choose which batch you are subtracting from above.',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // Exceeding stock warning banner
                  if (isExceeding) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.errorBg,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: AppColors.error.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.alertTriangle,
                            color: AppColors.error,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _selectedBatch != null
                                  ? 'Batch ${_selectedBatch!.batchNumber} only has ${_selectedBatch!.quantity.toInt()} units available. You cannot subtract more than that.'
                                  : 'You only have ${currentStock.toInt()} units available in stock.',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // Equivalent Units Preview
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: isExceeding
                          ? AppColors.errorBg
                          : AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: isExceeding
                            ? AppColors.error.withValues(alpha: 0.4)
                            : AppColors.border,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                isSheetsSupported
                                    ? 'Deducting: $sheets Sheets + $units Units ($subUnits Units)'
                                    : 'Deducting: $subUnits Units',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: isExceeding
                                      ? AppColors.error
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _selectedBatch != null
                                    ? 'Batch Remaining: ${isExceeding ? 0 : batchRemaining!.toInt()} Units'
                                    : 'Remaining: ${isExceeding ? 0 : remainingStock.toInt()} Units',
                                textAlign: TextAlign.end,
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isExceeding
                                      ? AppColors.error
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_selectedBatch != null) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Target Batch: ${_selectedBatch!.batchNumber}',
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Total Remaining: ${isExceeding ? 0 : remainingStock.toInt()} Units',
                                  textAlign: TextAlign.end,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('btn_confirm_subtract_stock'),
                      onPressed: isExceeding ||
                              subUnits <= 0 ||
                              !hasBatchSelection
                          ? null
                          : _handleSave,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.error,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                        disabledBackgroundColor: AppColors.error.withValues(
                          alpha: 0.3,
                        ),
                      ),
                      child: Text(
                        !hasBatchSelection
                            ? 'SELECT A BATCH TO SUBTRACT'
                            : (isExceeding
                                ? 'CANNOT EXCEED BATCH QUANTITY'
                                : 'SUBTRACT STOCK FROM INVENTORY'),
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// DEDICATED BATCHES & EXPIRY TAB VIEW (§5: BATCHES & EXPIRY REDESIGN)
// -------------------------------------------------------------

class _BatchesExpiryTabView extends ConsumerStatefulWidget {
  final TabController? tabController = null;
  const _BatchesExpiryTabView();

  @override
  ConsumerState<_BatchesExpiryTabView> createState() =>
      _BatchesExpiryTabViewState();
}

class _BatchesExpiryTabViewState extends ConsumerState<_BatchesExpiryTabView> {
  final TextEditingController _medicineNameController = TextEditingController();
  final FocusNode _medicineNameFocusNode = FocusNode();
  final TextEditingController _batchNumberController = TextEditingController();
  final FocusNode _batchNumberFocusNode = FocusNode();

  Timer? _searchDebounceTimer;
  String _searchQuery = '';
  Medicine? _selectedMedicine;
  DateTime? _expiryDate;
  int _reminderMonths = 3; // 1, 3, 6, 12 months before expiry
  bool _isSaving = false;
  List<MedicineBatch> _previousBatches = [];
  bool _isLoadingBatches = false;
  List<Medicine>? _cachedMeds;
  String? _medicineNameError;
  String? _batchNumberError;

  bool _hasFocusedForCurrentVisit = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didUpdateWidget(_BatchesExpiryTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabController != widget.tabController) {
      oldWidget.tabController?.removeListener(_handleTabTransition);
      oldWidget.tabController?.animation?.removeListener(_handleTabTransition);
      widget.tabController?.addListener(_handleTabTransition);
      widget.tabController?.animation?.addListener(_handleTabTransition);
    }
  }

  void _handleTabTransition() {
    final tc = widget.tabController;
    if (tc == null || !mounted) return;

    final anim = tc.animation;
    final double animValue = anim != null ? anim.value : tc.index.toDouble();
    final bool isSettledOnTab1 =
        (animValue - 1.0).abs() < 0.01 && !tc.indexIsChanging;
    final bool isAwayFromTab1 = (animValue - 1.0).abs() > 0.05;

    if (isAwayFromTab1) {
      // Swiping or navigating away from Batches & Expiry (Tab 1):
      // Remove focus and dismiss keyboard smoothly without leaving cursor or callbacks
      if (_medicineNameFocusNode.hasFocus || _batchNumberFocusNode.hasFocus) {
        _medicineNameFocusNode.unfocus();
        _batchNumberFocusNode.unfocus();
        FocusManager.instance.primaryFocus?.unfocus();
      }
      // Reset visit flag so returning to Tab 1 will focus again
      _hasFocusedForCurrentVisit = false;
    } else if (isSettledOnTab1) {
      // Exactly on Batches & Expiry (Tab 1) and transition animation has fully completed
      if (!_hasFocusedForCurrentVisit) {
        _hasFocusedForCurrentVisit = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final currentAnim = widget.tabController?.animation;
          final currentVal = currentAnim != null
              ? currentAnim.value
              : widget.tabController?.index.toDouble();
          final currentTc = widget.tabController;
          if (currentVal != null &&
              (currentVal - 1.0).abs() < 0.01 &&
              (currentTc == null || !currentTc.indexIsChanging)) {
            if (_selectedMedicine != null) {
              _batchNumberFocusNode.requestFocus();
            } else {
              _medicineNameFocusNode.requestFocus();
            }
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    widget.tabController?.removeListener(_handleTabTransition);
    widget.tabController?.animation?.removeListener(_handleTabTransition);
    _medicineNameController.dispose();
    _medicineNameFocusNode.dispose();
    _batchNumberFocusNode.dispose();
    _batchNumberController.dispose();
    super.dispose();
  }

  void _clearMedicineSelection() {
    setState(() {
      _selectedMedicine = null;
      _medicineNameController.clear();
      _searchQuery = '';
      _medicineNameError = null;
      _previousBatches = [];
    });
    _batchNumberFocusNode.unfocus();
    _medicineNameFocusNode.requestFocus();
  }

  void _selectOperationalMedicine(Medicine m) {
    setState(() {
      _selectedMedicine = m;
      _searchQuery = '';
      _medicineNameController.text = m.name;
      _medicineNameError = null;
      _batchNumberError = null;
    });
    _loadPreviousBatches(m.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _batchNumberFocusNode.requestFocus();
      }
    });
  }

  Future<void> _loadPreviousBatches(int medicineId) async {
    setState(() => _isLoadingBatches = true);
    final db = ref.read(databaseProvider);
    final list = await db.getBatchesForMedicine(medicineId);
    if (mounted) {
      setState(() {
        _previousBatches = list;
        _isLoadingBatches = false;
      });
    }
  }

  Future<void> _handleAssignBatch() async {
    if (_isSaving) return;

    final medName = _selectedMedicine != null
        ? _selectedMedicine!.name
        : _medicineNameController.text.trim();

    if (medName.isEmpty) {
      setState(() => _medicineNameError = 'Enter the medicine name');
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Enter the medicine name',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
      _medicineNameFocusNode.requestFocus();
      return;
    }

    final batchNum = _batchNumberController.text.trim();
    if (batchNum.isEmpty) {
      setState(() {
        _batchNumberError = 'Enter the batch number';
      });
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Enter the batch number',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
      _batchNumberFocusNode.requestFocus();
      return;
    }

    // Check duplicate batch number if assigning to an existing operational medicine profile
    if (_selectedMedicine != null) {
      final db = ref.read(databaseProvider);
      final isDuplicate = await db.hasBatchNumberForMedicine(
        medicineId: _selectedMedicine!.id,
        batchNumber: batchNum,
      );
      if (!mounted) return;
      if (isDuplicate) {
        setState(() {
          _batchNumberError =
              'This batch number already exists for this medicine.';
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'This batch number already exists for this medicine.',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 4),
          ),
        );
        _batchNumberFocusNode.requestFocus();
        return;
      }
    }

    if (_expiryDate == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Please select an expiry date.',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    if (_expiryDate!.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Expiry date needs to be valid.',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    if (!mounted) return;

    // Confirmation dialog before database insertion (§15)
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.calendarPlus,
              color: AppColors.primary,
              size: 22,
            ),
            const SizedBox(width: 8),
            Text(
              'Assign Batch',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to add this batch?',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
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
                  _batchDetailRow(
                    'Medicine:',
                    _selectedMedicine != null
                        ? _selectedMedicine!.name
                        : '$medName (Standalone)',
                  ),
                  const SizedBox(height: 6),
                  _batchDetailRow('Batch Number:', batchNum),
                  const SizedBox(height: 6),
                  _batchDetailRow(
                    'Expiry Date:',
                    IndianDateFormatter.format(_expiryDate),
                  ),
                  const SizedBox(height: 6),
                  _batchDetailRow(
                    'Expiry Reminder:',
                    '$_reminderMonths ${_reminderMonths == 1 ? "month" : "months"} before',
                  ),
                ],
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
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Confirm / Assign Batch'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isSaving = true);
    try {
      final db = ref.read(databaseProvider);
      final bool isOperational = _selectedMedicine != null;
      final String medDisplay = _selectedMedicine != null
          ? _selectedMedicine!.name
          : medName;

      if (isOperational) {
        // PATH A: Operational medicine batch assignment
        await db.assignBatchToMedicine(
          medicineId: _selectedMedicine!.id,
          batchNumber: batchNum,
          expiryDate: _expiryDate!,
          reminderDays: _reminderMonths * 30,
        );
        HapticFeedback.heavyImpact();
      } else {
        // PATH B: Standalone expiry record
        await db.addStandaloneExpiryRecord(
          medicineName: medName,
          batchNumber: batchNum,
          expiryDate: _expiryDate!,
          reminderDays: _reminderMonths * 30,
        );
        HapticFeedback.heavyImpact();
      }

      if (mounted) {
        setState(() {
          _isSaving = false;
          _selectedMedicine = null;
          _medicineNameController.clear();
          _searchQuery = '';
          _medicineNameError = null;
          _batchNumberController.clear();
          _batchNumberError = null;
          _expiryDate = null;
          _reminderMonths = 3;
          _previousBatches = [];
        });
        _batchNumberFocusNode.unfocus();
        _medicineNameFocusNode.unfocus();

        await showOperationSuccessDialog(
          context: context,
          title: 'Batch Assigned',
          subtitle: isOperational
              ? 'Batch $batchNum assigned to $medDisplay.'
              : 'Tracking expiry for $medDisplay (Batch: $batchNum). No stock created.',
          isDestructive: false,
        );
      }
    } on DuplicateBatchException catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _batchNumberError = e.message;
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.message,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 3),
          ),
        );
        _batchNumberFocusNode.requestFocus();
      }
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted && _isSaving) setState(() => _isSaving = false);
    }
  }

  static Widget _batchDetailRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  void _confirmDeleteBatch(
    BuildContext context,
    Medicine med,
    MedicineBatch batch,
  ) {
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
              'Delete Batch?',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'BATCH: ${batch.batchNumber}',
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Medicine: ${med.name}',
              style: GoogleFonts.inter(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                'This will permanently remove this batch record. The medicine profile itself and other batches will remain completely intact.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final db = ref.read(databaseProvider);
              await db.deleteBatch(batch.id);
              ref.invalidate(medicinesWithStockStreamProvider);
              ref.invalidate(activeMedicinesStreamProvider);
              ref.invalidate(sellMedicinesStreamProvider);
              HapticFeedback.heavyImpact();
              if (ctx.mounted) Navigator.pop(ctx);
              if (_selectedMedicine != null) {
                await _loadPreviousBatches(_selectedMedicine!.id);
              }
              if (context.mounted) {
                await showOperationSuccessDialog(
                  context: context,
                  title: 'Batch Deleted',
                  subtitle:
                      'Batch ${batch.batchNumber} of ${med.name} was removed.',
                  isDestructive: true,
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete Batch'),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchAutocompleteSuggestions(List<Medicine> meds) {
    final matching =
        meds
            .where(
              (m) =>
                  m.name.toLowerCase().contains(_searchQuery),
            )
            .toList()
          ..sort(
            (a, b) => AppDatabase.compareMedicinesBySearchPriority(
              a,
              b,
              _searchQuery,
            ),
          );
    final limitedMatching = matching.take(4).toList();

    if (limitedMatching.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      key: ValueKey('batch_suggestions_$_searchQuery'),
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...limitedMatching.map((m) {
              final placementText = m.placement.trim().isNotEmpty
                  ? m.placement.trim()
                  : '-';
              return ListTile(
                dense: true,
                leading: const Icon(
                  LucideIcons.pill,
                  color: AppColors.primary,
                  size: 20,
                ),
                title: Text(
                  m.name,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
                subtitle: Text(
                  'Placement: $placementText',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                trailing: const Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: AppColors.primary,
                ),
                onTap: () => _selectOperationalMedicine(m),
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(primaryNavIndexProvider, (previous, next) {
      if (next != 2) {
        // Leaving Stock Management entirely: remove focus and dismiss keyboard
        if (_medicineNameFocusNode.hasFocus || _batchNumberFocusNode.hasFocus) {
          _medicineNameFocusNode.unfocus();
          _batchNumberFocusNode.unfocus();
          FocusManager.instance.primaryFocus?.unfocus();
        }
        _hasFocusedForCurrentVisit = false;
      } else {
        // Returning to Stock Management: if active tab is Batches & Expiry, trigger focus check
        final tc = widget.tabController;
        if (tc != null && tc.index == 1) {
          _handleTabTransition();
        }
      }
    });

    final medicinesAsync = ref.watch(activeMedicinesStreamProvider);
    final recentBatchesAsync = ref.watch(recentTenBatchesStreamProvider);
    final now = DateTime.now();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // -------------------------------------------------------------
          // UNIFIED FORM: Assign Expiry Date & Track It
          // -------------------------------------------------------------
          TactileCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                      ),
                      child: const Icon(
                        LucideIcons.calendarPlus,
                        color: AppColors.primary,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Assign Expiry Date & Track It',
                        style: GoogleFonts.outfit(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Medicine Name Input
                TextFormField(
                  key: const Key('input_batch_medicine_name'),
                  controller: _medicineNameController,
                  focusNode: _medicineNameFocusNode,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (val) {
                    _searchDebounceTimer?.cancel();
                    _searchDebounceTimer = Timer(
                      const Duration(milliseconds: 100),
                      () {
                        if (!mounted) return;
                        setState(() {
                          _searchQuery = val.trim().toLowerCase();
                          if (_selectedMedicine != null &&
                              _searchQuery !=
                                  _selectedMedicine!.name.toLowerCase()) {
                            _selectedMedicine = null;
                            _previousBatches = [];
                          }
                          if (_medicineNameError != null) {
                            _medicineNameError = null;
                          }
                        });
                      },
                    );
                  },
                  decoration: InputDecoration(
                    labelText: 'Medicine Name *',
                    hintText: 'e.g. Paracetamol 500mg',
                    prefixIcon: const Icon(
                      LucideIcons.pill,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    suffixIcon:
                        (_medicineNameController.text.isNotEmpty ||
                            _selectedMedicine != null)
                        ? IconButton(
                            icon: const Icon(
                              LucideIcons.x,
                              size: 16,
                              color: AppColors.textMuted,
                            ),
                            onPressed: _clearMedicineSelection,
                            tooltip: 'Clear Medicine',
                          )
                        : null,
                    errorText: _medicineNameError,
                    errorStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.error,
                    ),
                  ),
                ),

                // Selected Medicine Status Chip or Standalone Helper Note
                if (_selectedMedicine != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          LucideIcons.checkCircle2,
                          size: 14,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Selected Profile: ${_selectedMedicine!.name}',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryDark,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        InkWell(
                          onTap: _clearMedicineSelection,
                          child: const Padding(
                            padding: EdgeInsets.all(2),
                            child: Icon(
                              Icons.close,
                              size: 15,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else if (_medicineNameController.text.trim().isNotEmpty &&
                    _searchQuery.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.info,
                        size: 12,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Tracking standalone expiry for entered name. No stock will be created.',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                // Autocomplete Suggestions (max 4 operational medicines)
                if (_searchQuery.isNotEmpty && _selectedMedicine == null)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 140),
                    child: medicinesAsync.when(
                      data: (meds) {
                        _cachedMeds = meds;
                        return _buildBatchAutocompleteSuggestions(meds);
                      },
                      loading: () {
                        if (_cachedMeds != null) {
                          return _buildBatchAutocompleteSuggestions(
                            _cachedMeds!,
                          );
                        }
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: LinearProgressIndicator(minHeight: 2),
                        );
                      },
                      error: (e, _) => const SizedBox.shrink(),
                    ),
                  ),

                const SizedBox(height: 11),

                // Batch Number Input
                TextFormField(
                  key: const Key('input_batch_number'),
                  controller: _batchNumberController,
                  focusNode: _batchNumberFocusNode,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) {
                    if (_batchNumberError != null) {
                      setState(() => _batchNumberError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Batch Number *',
                    hintText: 'e.g. BATCH-2024-01',
                    prefixIcon: const Icon(LucideIcons.tag, size: 18),
                    errorText: _batchNumberError,
                    errorStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.error,
                    ),
                  ),
                ),

                const SizedBox(height: 11),

                // Expiry Date (MM/YYYY) with auto slash insertion mask and month/year picker
                ExpiryMonthYearInputField(
                  key: const Key('batches_tab_expiry_input'),
                  pickerKey: const Key('btn_batches_tab_expiry_date'),
                  initialDate: _expiryDate,
                  onDateChanged: (picked) {
                    setState(() => _expiryDate = picked);
                  },
                ),

                const SizedBox(height: 11),

                // Expiry Reminder Chips
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Expiry Reminder',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      ' *',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.error,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [1, 2, 3, 6, 12].map((m) {
                    final isSelected = _reminderMonths == m;
                    return ChoiceChip(
                      label: Text(
                        '$m ${m == 1 ? "Mo" : "Mos"}',
                        style: TextStyle(
                          color: isSelected
                              ? Colors.white
                              : AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      ),
                      selected: isSelected,
                      onSelected: (s) =>
                          s ? setState(() => _reminderMonths = m) : null,
                      selectedColor: AppColors.primary,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),

                const SizedBox(height: 14),

                // Primary Submit Button: ASSIGN BATCH
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('btn_assign_batch'),
                    onPressed: _isSaving ? null : _handleAssignBatch,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(LucideIcons.check, size: 18),
                    label: Text(
                      _isSaving ? 'Assigning Batch...' : 'ASSIGN BATCH',
                      style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // -------------------------------------------------------------
          // BELOW FORM: PREVIOUSLY ASSIGNED BATCHES OR RECENT 10 BATCHES
          // -------------------------------------------------------------
          if (_selectedMedicine != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Previously Assigned Batches',
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                  ),
                  child: Text(
                    '${_previousBatches.length}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (_isLoadingBatches)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_previousBatches.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  'No batches assigned to ${_selectedMedicine!.name} yet.',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                ),
              )
            else
              ..._previousBatches.map((batch) {
                final bool isExpired = IndianDateFormatter.isBatchExpired(
                  batch.expiryDate,
                  now,
                );
                final bool isExpiringSoon =
                    IndianDateFormatter.isBatchExpiringSoon(
                      batch.expiryDate,
                      batch.reminderDays,
                      now,
                    );
                final reminderMonths = (batch.reminderDays / 30).round();

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TactileCard(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: isExpired
                                ? AppColors.expiredBg
                                : (isExpiringSoon
                                      ? AppColors.expiringSoonBg
                                      : AppColors.primarySoft),
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Icon(
                            isExpired
                                ? LucideIcons.alertOctagon
                                : (isExpiringSoon
                                      ? LucideIcons.clock
                                      : LucideIcons.tag),
                            color: isExpired
                                ? AppColors.expired
                                : (isExpiringSoon
                                      ? AppColors.expiringSoon
                                      : AppColors.primary),
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Batch #',
                                        style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      Text(
                                        batch.batchNumber,
                                        style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(width: 6),
                                  if (isExpired)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.expiredBg,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
                                        ),
                                      ),
                                      child: Text(
                                        'EXPIRED',
                                        style: GoogleFonts.inter(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.expired,
                                        ),
                                      ),
                                    )
                                  else if (isExpiringSoon)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.expiringSoonBg,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
                                        ),
                                      ),
                                      child: Text(
                                        'EXPIRING SOON',
                                        style: GoogleFonts.inter(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.expiringSoon,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Expiry: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)} • Alert: ${reminderMonths > 0 ? '$reminderMonths mos before' : '${batch.reminderDays} days before'}',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            LucideIcons.trash2,
                            size: 16,
                            color: AppColors.textMuted,
                          ),
                          onPressed: () => _confirmDeleteBatch(
                            context,
                            _selectedMedicine!,
                            batch,
                          ),
                          tooltip: 'Delete Batch',
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ] else ...[
            recentBatchesAsync.when(
              data: (recentUnifiedBatches) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Recent 10 Batches',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (recentUnifiedBatches.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '(${recentUnifiedBatches.length})',
                                  style: GoogleFonts.outfit(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        InkWell(
                          key: const Key('btn_bulk_delete_batches'),
                          onTap: () => _handleBulkDeleteBatches(),
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  LucideIcons.trash2,
                                  size: 15,
                                  color: AppColors.error,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'DELETE ALL BATCHES',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.error,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (recentUnifiedBatches.isEmpty)
                      const EmptyStateView(
                        icon: LucideIcons.layers,
                        title: 'No Batches Recorded',
                        description:
                            'Assign a batch above to track expiry dates.',
                      )
                    else ...[
                      ...recentUnifiedBatches.map((unifiedItem) {
                        if (unifiedItem is StandardBatchUnifiedItem) {
                          final med = unifiedItem.med;
                          final batch = unifiedItem.batch;
                          final isExpired = IndianDateFormatter.isBatchExpired(
                            batch.expiryDate,
                            now,
                          );
                          final isExpiringSoon =
                              IndianDateFormatter.isBatchExpiringSoon(
                                batch.expiryDate,
                                batch.reminderDays,
                                now,
                              );
                          final reminderMonths = (batch.reminderDays / 30)
                              .round();

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TactileCard(
                              padding: const EdgeInsets.all(12),
                              onTap: () {
                                // Open dedicated Batch Profile sheet (§9, §10)
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (ctx) => _BatchDetailModalSheet(
                                    medicine: med,
                                    batch: batch,
                                    db: ref.read(databaseProvider),
                                  ),
                                );
                              },
                              child: Row(
                                children: [
                                  // Distinguishable Batch Tag badge (§17)
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: isExpired
                                          ? AppColors.expiredBg
                                          : (isExpiringSoon
                                                ? AppColors.expiringSoonBg
                                                : AppColors.surfaceElevated),
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                      border: Border.all(
                                        color: isExpired
                                            ? AppColors.expired.withValues(
                                                alpha: 0.4,
                                              )
                                            : (isExpiringSoon
                                                  ? AppColors.expiringSoon
                                                        .withValues(alpha: 0.4)
                                                  : AppColors.primary
                                                        .withValues(
                                                          alpha: 0.25,
                                                        )),
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          isExpired
                                              ? LucideIcons.alertOctagon
                                              : (isExpiringSoon
                                                    ? LucideIcons.clock
                                                    : LucideIcons.tag),
                                          color: isExpired
                                              ? AppColors.expired
                                              : (isExpiringSoon
                                                    ? AppColors.expiringSoon
                                                    : AppColors.primary),
                                          size: 16,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'BATCH',
                                          style: GoogleFonts.inter(
                                            fontSize: 8,
                                            fontWeight: FontWeight.w800,
                                            color: isExpired
                                                ? AppColors.expired
                                                : (isExpiringSoon
                                                      ? AppColors.expiringSoon
                                                      : AppColors.primary),
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                batch.batchNumber,
                                                style: GoogleFonts.outfit(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 14.5,
                                                  color: AppColors.textPrimary,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (isExpired)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.expiredBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppRadii.sm,
                                                      ),
                                                  border: Border.all(
                                                    color: AppColors.expired
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                ),
                                                child: Text(
                                                  'EXPIRED',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppColors.expired,
                                                  ),
                                                ),
                                              )
                                            else if (isExpiringSoon)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      AppColors.expiringSoonBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppRadii.sm,
                                                      ),
                                                  border: Border.all(
                                                    color: AppColors
                                                        .expiringSoon
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                ),
                                                child: Text(
                                                  'EXPIRING SOON',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color:
                                                        AppColors.expiringSoon,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          med.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 2),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Row(
                                            children: [
                                              Icon(
                                                LucideIcons.calendar,
                                                size: 11,
                                                color: AppColors.textMuted,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Expiry: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)}',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondary,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                '•',
                                                style: TextStyle(
                                                  color: AppColors.textMuted,
                                                  fontSize: 10,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Icon(
                                                LucideIcons.bell,
                                                size: 11,
                                                color: AppColors.textMuted,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                reminderMonths > 0
                                                    ? '$reminderMonths mos alert'
                                                    : '${batch.reminderDays}d alert',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(
                                    LucideIcons.chevronRight,
                                    size: 16,
                                    color: AppColors.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          );
                        } else if (unifiedItem is StandaloneBatchUnifiedItem) {
                          final standalone = unifiedItem.record;
                          final isExpired = IndianDateFormatter.isBatchExpired(
                            standalone.expiryDate,
                            now,
                          );
                          final isExpiringSoon =
                              IndianDateFormatter.isBatchExpiringSoon(
                                standalone.expiryDate,
                                standalone.reminderDays,
                                now,
                              );
                          final reminderMonths = (standalone.reminderDays / 30)
                              .round();

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TactileCard(
                              padding: const EdgeInsets.all(12),
                              onTap: () {
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (ctx) =>
                                      _StandaloneExpiryDetailModalSheet(
                                        record: standalone,
                                        db: ref.read(databaseProvider),
                                      ),
                                );
                              },
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: isExpired
                                          ? AppColors.expiredBg
                                          : (isExpiringSoon
                                                ? AppColors.expiringSoonBg
                                                : AppColors.surfaceElevated),
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                      border: Border.all(
                                        color: isExpired
                                            ? AppColors.expired.withValues(
                                                alpha: 0.4,
                                              )
                                            : (isExpiringSoon
                                                  ? AppColors.expiringSoon
                                                        .withValues(alpha: 0.4)
                                                  : AppColors.primary
                                                        .withValues(
                                                          alpha: 0.25,
                                                        )),
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          isExpired
                                              ? LucideIcons.alertOctagon
                                              : (isExpiringSoon
                                                    ? LucideIcons.clock
                                                    : LucideIcons.tag),
                                          color: isExpired
                                              ? AppColors.expired
                                              : (isExpiringSoon
                                                    ? AppColors.expiringSoon
                                                    : AppColors.primary),
                                          size: 16,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'TRACKER',
                                          style: GoogleFonts.inter(
                                            fontSize: 7.5,
                                            fontWeight: FontWeight.w800,
                                            color: isExpired
                                                ? AppColors.expired
                                                : (isExpiringSoon
                                                      ? AppColors.expiringSoon
                                                      : AppColors.primary),
                                            letterSpacing: 0.2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                standalone.medicineName,
                                                style: GoogleFonts.outfit(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 14.5,
                                                  color: AppColors.textPrimary,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppColors.primarySoft,
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                'UNIQUE',
                                                style: GoogleFonts.inter(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.primaryDark,
                                                ),
                                              ),
                                            ),
                                            if (isExpired) ...[
                                              const SizedBox(width: 4),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.expiredBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppRadii.sm,
                                                      ),
                                                  border: Border.all(
                                                    color: AppColors.expired
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                ),
                                                child: Text(
                                                  'EXPIRED',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppColors.expired,
                                                  ),
                                                ),
                                              ),
                                            ] else if (isExpiringSoon) ...[
                                              const SizedBox(width: 4),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      AppColors.expiringSoonBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppRadii.sm,
                                                      ),
                                                  border: Border.all(
                                                    color: AppColors
                                                        .expiringSoon
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                ),
                                                child: Text(
                                                  'EXPIRING SOON',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color:
                                                        AppColors.expiringSoon,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Batch: ',
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                            Text(
                                              standalone.batchNumber,
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Row(
                                            children: [
                                              Icon(
                                                LucideIcons.calendar,
                                                size: 11,
                                                color: AppColors.textMuted,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Expiry: ${IndianDateFormatter.formatMonthYear(standalone.expiryDate)}',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondary,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                '•',
                                                style: TextStyle(
                                                  color: AppColors.textMuted,
                                                  fontSize: 10,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Icon(
                                                LucideIcons.bell,
                                                size: 11,
                                                color: AppColors.textMuted,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                reminderMonths > 0
                                                    ? '$reminderMonths mos alert'
                                                    : '${standalone.reminderDays}d alert',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(
                                    LucideIcons.chevronRight,
                                    size: 16,
                                    color: AppColors.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      }),
                    ],
                  ],
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _handleBulkDeleteBatches() async {
    final db = ref.read(databaseProvider);
    final count = await db.getEligibleBatchesAndTrackersCount();
    if (!mounted) return;

    if (count <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No eligible batch or expiry-tracking records found to delete.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Stage 1 Confirmation (§19)
    final shouldContinue = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertTriangle,
              color: AppColors.warning,
              size: 22,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Delete Batch Records?',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Your database currently contains $count eligible batch and expiry-tracking records. '
          'Continuing will permanently delete these records. This action cannot be undone.\n\n'
          'Note: Stock-bearing batches and records referenced in sales or purchases will be preserved.',
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('btn_cancel_batch_delete_step1'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('btn_continue_batch_delete_step1'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (shouldContinue != true || !mounted) return;

    // Stage 2 Confirmation (§20)
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertOctagon,
              color: AppColors.error,
              size: 22,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Are you absolutely sure?',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'This will permanently delete the selected batch and expiry-tracking records. '
          'Are you sure you want to proceed?',
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('btn_cancel_batch_delete_step2'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('btn_confirm_batch_delete_step2'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Yes, Delete All'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final deletedCount = await db.deleteEligibleBatchesAndTrackers();
    ref.invalidate(recentTenBatchesStreamProvider);
    ref.invalidate(medicinesWithStockStreamProvider);
    ref.invalidate(activeMedicinesStreamProvider);
    ref.invalidate(sellMedicinesStreamProvider);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Successfully deleted $deletedCount batch and expiry records.',
        ),
        backgroundColor: AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

// -------------------------------------------------------------
// DEDICATED RECENT BATCH PROFILE MODAL SHEET (§10, §11, §12)
// -------------------------------------------------------------

class _BatchDetailModalSheet extends ConsumerStatefulWidget {
  final Medicine medicine;
  final MedicineBatch batch;
  final AppDatabase db;

  const _BatchDetailModalSheet({
    required this.medicine,
    required this.batch,
    required this.db,
  });

  @override
  ConsumerState<_BatchDetailModalSheet> createState() =>
      _BatchDetailModalSheetState();
}

class _BatchDetailModalSheetState
    extends ConsumerState<_BatchDetailModalSheet> {
  late MedicineBatch _currentBatch;

  @override
  void initState() {
    super.initState();
    _currentBatch = widget.batch;
  }

  Future<void> _handleEdit(BuildContext context) async {
    final result = await showEditBatchDetailsDialog(
      context: context,
      medicine: widget.medicine,
      batch: _currentBatch,
    );

    if (result != null && context.mounted) {
      try {
        await widget.db.updateBatchDetails(
          batchId: _currentBatch.id,
          batchNumber: result.batchNumber,
          expiryDate: result.expiryDate,
          reminderDays: result.reminderDays,
          quantity: result.quantity,
          purchasePrice: result.purchasePrice,
        );
        HapticFeedback.mediumImpact();
        ref.invalidate(recentTenBatchesStreamProvider);
        ref.invalidate(storageMedicinesStreamProvider);
        ref.invalidate(dashboardRecentMedicinesProvider);
        ref.invalidate(allBatchesWithMedicineStreamProvider);

        if (mounted) {
          setState(() {
            _currentBatch = _currentBatch.copyWith(
              batchNumber: result.batchNumber,
              expiryDate: result.expiryDate,
              reminderDays: result.reminderDays,
              quantity: result.quantity,
              purchasePrice: result.purchasePrice,
            );
          });
        }

        if (context.mounted) {
          Navigator.pop(context); // Close bottom sheet
          await showOperationSuccessDialog(
            context: context,
            title: 'Batch Updated',
            subtitle: 'Batch ${result.batchNumber} details have been updated.',
            isDestructive: false,
          );
        }
      } on DuplicateBatchException catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                e.message,
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              backgroundColor: AppColors.error,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    }
  }

  Future<void> _handleDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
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
              'Delete Batch?',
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
              'BATCH: ${_currentBatch.batchNumber}',
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Medicine: ${widget.medicine.name}',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                'This will permanently remove this batch record. The medicine profile itself and other batches will remain completely intact.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.error,
                  fontWeight: FontWeight.w600,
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
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete Batch'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await widget.db.deleteBatch(_currentBatch.id);
      ref.invalidate(recentTenBatchesStreamProvider);
      ref.invalidate(medicinesWithStockStreamProvider);
      ref.invalidate(activeMedicinesStreamProvider);
      ref.invalidate(sellMedicinesStreamProvider);
      HapticFeedback.heavyImpact();
      if (context.mounted) {
        Navigator.pop(context); // Close bottom sheet
        await showOperationSuccessDialog(
          context: context,
          title: 'Batch Deleted',
          subtitle:
              'Batch ${_currentBatch.batchNumber} of ${widget.medicine.name} was removed.',
          isDestructive: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isExpired = IndianDateFormatter.isBatchExpired(
      _currentBatch.expiryDate,
      now,
    );
    final isExpiringSoon = IndianDateFormatter.isBatchExpiringSoon(
      _currentBatch.expiryDate,
      _currentBatch.reminderDays,
      now,
    );
    final reminderMonths = (_currentBatch.reminderDays / 30).round();
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    final placementText = widget.medicine.placement.trim().isNotEmpty
        ? widget.medicine.placement.trim()
        : '-';

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 20)),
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

          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.medicine.name,
                      style: GoogleFonts.outfit(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Status & Placement Row
          Row(
            children: [
              if (isExpired)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.expiredBg,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.expired.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.alertOctagon,
                        size: 13,
                        color: AppColors.expired,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'EXPIRED',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.expired,
                        ),
                      ),
                    ],
                  ),
                )
              else if (isExpiringSoon)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.expiringSoonBg,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.expiringSoon.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.clock,
                        size: 13,
                        color: AppColors.expiringSoon,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'EXPIRING SOON',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.expiringSoon,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.checkCircle2,
                        size: 13,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'ACTIVE',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                ),
              if (AppDatabase.isOperationalMedicine(widget.medicine) &&
                  widget.medicine.placement.trim().isNotEmpty &&
                  widget.medicine.placement.trim() != '-') ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.mapPin,
                        size: 12,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Placement: $placementText',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          // Prominent Batch Details Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'BATCH DETAILS',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Batch Number',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        _currentBatch.batchNumber,
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Expiry Date',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      IndianDateFormatter.format(_currentBatch.expiryDate),
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isExpired
                            ? AppColors.expired
                            : (isExpiringSoon
                                  ? AppColors.expiringSoon
                                  : AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Reminder Alert',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      reminderMonths > 0
                          ? '$reminderMonths ${reminderMonths == 1 ? "month" : "months"} before'
                          : '${_currentBatch.reminderDays} days before',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Assigned On',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      (_currentBatch.createdAt.hour == 0 &&
                              _currentBatch.createdAt.minute == 0 &&
                              _currentBatch.createdAt.second == 0)
                          ? DateFormat('dd MMM yyyy')
                              .format(_currentBatch.createdAt)
                          : DateFormat('dd MMM yyyy, hh:mm a')
                              .format(_currentBatch.createdAt),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Actions: EDIT & DELETE
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _handleDelete(context),
                  icon: const Icon(
                    LucideIcons.trash2,
                    size: 16,
                    color: AppColors.error,
                  ),
                  label: Text(
                    'Delete',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.error,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(
                      color: AppColors.error.withValues(alpha: 0.4),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _handleEdit(context),
                  icon: const Icon(LucideIcons.edit2, size: 16),
                  label: Text(
                    'Edit Batch',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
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
            ],
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// STANDALONE EXPIRY RECORD DETAIL MODAL SHEET
// -------------------------------------------------------------

class _StandaloneExpiryDetailModalSheet extends StatefulWidget {
  final StandaloneExpiryRecord record;
  final AppDatabase db;

  const _StandaloneExpiryDetailModalSheet({
    required this.record,
    required this.db,
  });

  @override
  State<_StandaloneExpiryDetailModalSheet> createState() =>
      _StandaloneExpiryDetailModalSheetState();
}

class _StandaloneExpiryDetailModalSheetState
    extends State<_StandaloneExpiryDetailModalSheet> {
  late StandaloneExpiryRecord _currentRecord;

  @override
  void initState() {
    super.initState();
    _currentRecord = widget.record;
  }

  Future<void> _handleEdit(BuildContext context) async {
    final nameCtrl = TextEditingController(text: _currentRecord.medicineName);
    final batchCtrl = TextEditingController(text: _currentRecord.batchNumber);
    final notesCtrl = TextEditingController(text: _currentRecord.notes ?? '');
    DateTime editExpiry = _currentRecord.expiryDate;
    int editReminderMonths = (_currentRecord.reminderDays / 30).round();
    if (editReminderMonths != 1 &&
        editReminderMonths != 2 &&
        editReminderMonths != 3 &&
        editReminderMonths != 6 &&
        editReminderMonths != 12) {
      editReminderMonths = 3;
    }
    String? errorText;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          title: Row(
            children: [
              const Icon(LucideIcons.edit2, size: 20, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                'Edit Expiry Tracking',
                style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Medicine Name *',
                    prefixIcon: Icon(LucideIcons.pill, size: 18),
                  ),
                  onChanged: (_) {
                    if (errorText != null) setDlgState(() => errorText = null);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: batchCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Batch Number *',
                    prefixIcon: Icon(LucideIcons.tag, size: 18),
                  ),
                  onChanged: (_) {
                    if (errorText != null) setDlgState(() => errorText = null);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Expiry Date *',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          IndianDateFormatter.formatMonthYear(editExpiry),
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await IndianDateFormatter.pickMonthYear(
                          context: context,
                          initialDate: editExpiry,
                        );
                        if (picked != null) {
                          setDlgState(() => editExpiry = picked);
                        }
                      },
                      icon: const Icon(LucideIcons.calendar, size: 15),
                      label: const Text('Expiry Date'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Expiry Reminder *',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [1, 2, 3, 6, 12].map((m) {
                    final isSel = editReminderMonths == m;
                    return ChoiceChip(
                      label: Text(
                        '$m ${m == 1 ? "Mo" : "Mos"}',
                        style: TextStyle(
                          color: isSel ? Colors.white : AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      ),
                      selected: isSel,
                      onSelected: (s) => s
                          ? setDlgState(() => editReminderMonths = m)
                          : null,
                      selectedColor: AppColors.primary,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Notes (Optional)',
                    prefixIcon: Icon(LucideIcons.fileText, size: 18),
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorText!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final batch = batchCtrl.text.trim();
                if (name.isEmpty) {
                  setDlgState(() => errorText = 'Enter medicine name');
                  return;
                }
                if (batch.isEmpty) {
                  setDlgState(() => errorText = 'Enter batch number');
                  return;
                }
                final updated = await widget.db.updateStandaloneExpiryRecord(
                  _currentRecord.id,
                  medicineName: name,
                  batchNumber: batch,
                  expiryDate: editExpiry,
                  reminderDays: editReminderMonths * 30,
                  notes: notesCtrl.text.trim().isNotEmpty
                      ? notesCtrl.text.trim()
                      : null,
                );
                if (updated) {
                  setState(() {
                    _currentRecord = _currentRecord.copyWith(
                      medicineName: name,
                      batchNumber: batch,
                      expiryDate: editExpiry,
                      reminderDays: editReminderMonths * 30,
                      notes: Value(
                        notesCtrl.text.trim().isNotEmpty
                            ? notesCtrl.text.trim()
                            : null,
                      ),
                      updatedAt: DateTime.now(),
                    );
                  });
                }
                if (dlgCtx.mounted) Navigator.pop(dlgCtx, true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && context.mounted) {
      await showOperationSuccessDialog(
        context: context,
        title: 'Record Updated',
        subtitle:
            'Expiry tracking for ${_currentRecord.medicineName} was updated.',
        isDestructive: false,
      );
    }
  }

  Future<void> _handleDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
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
              'Delete Expiry Tracker?',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'RECORD: ${_currentRecord.medicineName}',
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Batch: ${_currentRecord.batchNumber}',
              style: GoogleFonts.inter(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                'This will permanently delete this standalone expiry tracking record and remove its expiry reminders.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.error,
                  fontWeight: FontWeight.w600,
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
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete Tracker'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await widget.db.deleteStandaloneExpiryRecord(_currentRecord.id);
      HapticFeedback.heavyImpact();
      if (context.mounted) {
        Navigator.pop(context); // Close bottom sheet
        await showOperationSuccessDialog(
          context: context,
          title: 'Tracker Deleted',
          subtitle:
              'Standalone expiry tracker for ${_currentRecord.medicineName} was removed.',
          isDestructive: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isExpired = IndianDateFormatter.isBatchExpired(
      _currentRecord.expiryDate,
      now,
    );
    final isExpiringSoon = IndianDateFormatter.isBatchExpiringSoon(
      _currentRecord.expiryDate,
      _currentRecord.reminderDays,
      now,
    );
    final reminderMonths = (_currentRecord.reminderDays / 30).round();
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 20)),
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

          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _currentRecord.medicineName,
                      style: GoogleFonts.outfit(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Batch: ${_currentRecord.batchNumber}',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Badges Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  'STANDALONE TRACKER',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (isExpired)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.expiredBg,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.expired.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.alertOctagon,
                        size: 13,
                        color: AppColors.expired,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'EXPIRED',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.expired,
                        ),
                      ),
                    ],
                  ),
                )
              else if (isExpiringSoon)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.expiringSoonBg,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.expiringSoon.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.clock,
                        size: 13,
                        color: AppColors.expiringSoon,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'EXPIRING SOON',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.expiringSoon,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.full),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.checkCircle2,
                        size: 13,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'ACTIVE',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Clarification Notice
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                const Icon(
                  LucideIcons.info,
                  size: 16,
                  color: AppColors.primaryDark,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tracks batch expiry only. Does not create stock or add to Medicine Storage inventory.',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Details Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Batch Number',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      _currentRecord.batchNumber,
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Expiry Date',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      IndianDateFormatter.format(_currentRecord.expiryDate),
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isExpired
                            ? AppColors.expired
                            : (isExpiringSoon
                                  ? AppColors.expiringSoon
                                  : AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Reminder Alert',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      reminderMonths > 0
                          ? '$reminderMonths ${reminderMonths == 1 ? "month" : "months"} before'
                          : '${_currentRecord.reminderDays} days before',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                if (_currentRecord.notes != null &&
                    _currentRecord.notes!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Notes',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Flexible(
                        child: Text(
                          _currentRecord.notes!,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppColors.textPrimary,
                          ),
                          textAlign: TextAlign.right,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Actions: EDIT & DELETE
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _handleDelete(context),
                  icon: const Icon(
                    LucideIcons.trash2,
                    size: 16,
                    color: AppColors.error,
                  ),
                  label: Text(
                    'Delete',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.error,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(
                      color: AppColors.error.withValues(alpha: 0.4),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _handleEdit(context),
                  icon: const Icon(LucideIcons.edit2, size: 16),
                  label: Text(
                    'Edit Record',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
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
            ],
          ),
        ],
      ),
    );
  }
}
