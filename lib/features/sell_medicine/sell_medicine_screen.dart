import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/error_recovery_service.dart';
import 'widgets/dedicated_medicine_selling_sheet.dart';

enum _SellSearchMode { medicine, batch }

class SellMedicineScreen extends ConsumerStatefulWidget {
  const SellMedicineScreen({super.key});

  @override
  ConsumerState<SellMedicineScreen> createState() => _SellMedicineScreenState();
}

class _SellMedicineScreenState extends ConsumerState<SellMedicineScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final TextEditingController _batchSearchController = TextEditingController();
  final FocusNode _batchSearchFocusNode = FocusNode();
  final ValueNotifier<bool> _isCartExpanded = ValueNotifier<bool>(false);
  Timer? _searchDebounceTimer;
  Timer? _batchSearchDebounceTimer;
  _SellSearchMode _searchMode = _SellSearchMode.medicine;
  late CartNotifier _cartNotifier;

  @override
  void initState() {
    super.initState();
    _cartNotifier = ref.read(cartProvider.notifier);
    // Automatic search focus on entering Sell Medicine (§5, Phase 2)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocusNode.requestFocus();
        _searchController.selection = TextSelection.fromPosition(
          TextPosition(offset: _searchController.text.length),
        );
        SystemChannels.textInput.invokeMethod('TextInput.show');
      }
    });
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _batchSearchDebounceTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _batchSearchController.dispose();
    _batchSearchFocusNode.dispose();
    _isCartExpanded.dispose();
    if (_cartNotifier.mounted) {
      _cartNotifier.resetSession();
    }
    super.dispose();
  }

  void _refocusSearch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (_searchMode == _SellSearchMode.medicine) {
          _searchFocusNode.requestFocus();
          _searchController.selection = TextSelection.fromPosition(
            TextPosition(offset: _searchController.text.length),
          );
        } else {
          _batchSearchFocusNode.requestFocus();
          _batchSearchController.selection = TextSelection.fromPosition(
            TextPosition(offset: _batchSearchController.text.length),
          );
        }
        SystemChannels.textInput.invokeMethod('TextInput.show');
      }
    });
  }

  void _onSearchChanged(String val) {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        final query = val.trim();
        ref.read(sellSearchQueryProvider.notifier).state = query.toLowerCase();
      }
    });
  }

  void _onBatchSearchChanged(String val) {
    _batchSearchDebounceTimer?.cancel();
    _batchSearchDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        ref.read(sellBatchSearchQueryProvider.notifier).state = val.trim();
      }
    });
  }

  void _onDirectSellBatch(
    Medicine med,
    MedicineBatch batch,
    double qty, {
    String sellingMode = 'units',
  }) {
    final cart = ref.read(cartProvider);
    final double reservedUnitsForBatch = cart.items
        .where(
          (i) =>
              i.explicitBatchId == batch.id ||
              (i.medicine.id == med.id && i.batchNumber == batch.batchNumber),
        )
        .fold(
          0.0,
          (sum, i) =>
              sum +
              (i.sellingMode == 'sheets' && i.medicine.unitsPerSheet > 1
                  ? i.quantity * i.medicine.unitsPerSheet
                  : i.quantity),
        );
    final double available = math.max(
      0.0,
      batch.quantity - reservedUnitsForBatch,
    );

    final double requiredUnits =
        (sellingMode == 'sheets' && med.unitsPerSheet > 1)
        ? (qty * med.unitsPerSheet)
        : qty;

    if (requiredUnits > available) {
      _showInsufficientStockDialog(medicineName: med.name);
      return;
    }

    HapticFeedback.mediumImpact();
    ref
        .read(cartProvider.notifier)
        .addToCart(
          med,
          qty,
          sellingMode: sellingMode,
          explicitBatchId: batch.id,
          sheetQuantity: sellingMode == 'sheets' ? qty.toInt() : 0,
          unitQuantity: sellingMode == 'units' ? qty.toInt() : 0,
          batchNumber: batch.batchNumber,
        );

    final settings = ref.read(storeSettingsStreamProvider).asData?.value;
    if (settings != null) {
      ref.read(cartProvider.notifier).checkAndApplyDefaults(settings);
    }

    ref.read(saleSuccessResetNotifierProvider.notifier).state++;
  }

  void _openDedicatedSellingSection(
    MedicineWithStock medWithStock, {
    String? matchedBatchNumber,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DedicatedMedicineSellingSheet(
        item: medWithStock,
        matchedBatchNumber: matchedBatchNumber,
        onSell: (item, qty, sheets, units, sellingMode, batch) {
          _onSellWithExplicitBatch(
            item,
            qty,
            sheets: sheets,
            units: units,
            sellingMode: sellingMode,
            batch: batch,
          );
        },
      ),
    );
  }

  void _onSellWithExplicitBatch(
    MedicineWithStock medWithStock,
    double qty, {
    required int sheets,
    required int units,
    required String sellingMode,
    required MedicineBatch batch,
  }) {
    final med = medWithStock.medicine;
    HapticFeedback.mediumImpact();
    ref
        .read(cartProvider.notifier)
        .addToCart(
          med,
          qty,
          sellingMode: sellingMode,
          explicitBatchId: batch.id,
          sheetQuantity: sheets,
          unitQuantity: units,
          batchNumber: batch.batchNumber,
        );

    final settings = ref.read(storeSettingsStreamProvider).asData?.value;
    if (settings != null) {
      ref.read(cartProvider.notifier).checkAndApplyDefaults(settings);
    }

    _searchDebounceTimer?.cancel();
    _searchController.clear();
    ref.read(sellSearchQueryProvider.notifier).state = '';
    ref.read(saleSuccessResetNotifierProvider.notifier).state++;
    _refocusSearch();

    // Requirement 4F: Remove intrusive success popup when item is added to cart
  }

  void _showInsufficientStockDialog({String? medicineName}) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        backgroundColor: AppColors.surface,
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertTriangle,
              color: AppColors.error,
              size: 22,
            ),
            const SizedBox(width: 8),
            Text(
              'Insufficient Stock',
              style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
        content: Text(
          "You entered more than the available quantity. We don't have enough stock for this sale.",
          style: GoogleFonts.inter(
            fontSize: 14,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
            ),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _onSellPressed(
    MedicineWithStock medWithStock,
    double qty,
    String sellingMode,
  ) {
    final med = medWithStock.medicine;

    // 1. Validate Stock considering existing items in cart (§1)
    final currentCart = ref.read(cartProvider);
    final double alreadyInCartBaseUnits = currentCart.items
        .where((i) => i.medicine.id == med.id)
        .fold(
          0.0,
          (sum, i) =>
              sum +
              (i.sellingMode == 'sheets' && i.medicine.unitsPerSheet > 1
                  ? i.quantity * i.medicine.unitsPerSheet
                  : i.quantity),
        );

    final double requestedBaseUnits =
        (sellingMode == 'sheets' && med.unitsPerSheet > 1)
        ? qty * med.unitsPerSheet
        : qty;

    final double availableUnits = math.max(
      0.0,
      medWithStock.totalStock - alreadyInCartBaseUnits,
    );

    if (requestedBaseUnits > availableUnits) {
      HapticFeedback.heavyImpact();
      _showInsufficientStockDialog(medicineName: med.name);
      return;
    }

    // 2. Add to Cart with independent sellingMode (§1, §3)
    HapticFeedback.mediumImpact();
    ref
        .read(cartProvider.notifier)
        .addToCart(med, qty, sellingMode: sellingMode);

    final settings = ref.read(storeSettingsStreamProvider).asData?.value;
    if (settings != null) {
      ref.read(cartProvider.notifier).checkAndApplyDefaults(settings);
    }

    // 3. Clear search and auto-refocus search immediately without popup (§6)
    _searchDebounceTimer?.cancel();
    _searchController.clear();
    ref.read(sellSearchQueryProvider.notifier).state = '';
    ref.read(saleSuccessResetNotifierProvider.notifier).state++;
    _refocusSearch();
  }

  Future<void> _handleCompleteSale() async {
    final cart = ref.read(cartProvider);
    if (cart.items.isEmpty) return;
    if (cart.isCompletingSale)
      return; // Prevent duplicate transaction trigger (§11)
    if (!DebounceLock.acquire(
      'open_complete_sale_dialog',
      duration: const Duration(milliseconds: 1500),
    )) {
      return;
    }

    // Unfocus active keyboard to eliminate frame stutter during dialog slide-in (§5)
    FocusManager.instance.primaryFocus?.unfocus();

    // 1. Identify medicines in cart that have 0 rupees as selling price
    final zeroPriceMedicines = <int, Medicine>{};
    for (final item in cart.items) {
      if (item.medicine.sellingPrice <= 0 || item.unitPrice <= 0) {
        zeroPriceMedicines[item.medicine.id] = item.medicine;
      }
    }

    if (zeroPriceMedicines.isNotEmpty) {
      final updatedPrices = await showDialog<Map<int, double>>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (ctx) => MissingSellingPricesDialog(
          medicines: zeroPriceMedicines.values.toList(),
        ),
      );

      if (updatedPrices == null || updatedPrices.isEmpty) {
        // User cancelled without setting prices
        return;
      }

      final db = ref.read(databaseProvider);
      for (final entry in updatedPrices.entries) {
        final medId = entry.key;
        final unitPrice = entry.value;
        // Permanently update medicine profile in SQLite (medicine storage)
        await db.updateMedicineSellingPrice(medId, unitPrice);
        // Update cart line items with new unit/sheet price
        ref.read(cartProvider.notifier).updateMedicinePrice(medId, unitPrice);
      }

      // Invalidate relevant streams
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(batchesForSellingStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
    }

    if (!mounted) return;

    final freshCart = ref.read(cartProvider);

    // Complete Sale Confirmation with Optional Patient Details (§20, §21, §24, §25)
    final saleData =
        await showDialog<
          ({
            String? patientName,
            String? patientMobile,
            String? doctorName,
            double? finalTotal,
            double overallDiscountPercent,
            double totalDiscountAmount,
            double taxAmount,
          })
        >(
          context: context,
          barrierDismissible: false,
          useRootNavigator: true,
          builder: (ctx) => _CompleteSaleConfirmationDialog(
            cart: freshCart,
            db: ref.read(databaseProvider),
          ),
        );

    if (saleData == null) return;

    try {
      final sale = await ref
          .read(cartProvider.notifier)
          .completeSale(
            finalTotal: saleData.finalTotal,
            overallDiscountPercent: saleData.overallDiscountPercent,
            totalDiscountAmount: saleData.totalDiscountAmount,
            taxAmount: saleData.taxAmount,
            patientName: saleData.patientName,
            patientMobile: saleData.patientMobile,
            doctorName: saleData.doctorName,
          );
      HapticFeedback.heavyImpact();
      if (cart.items.isNotEmpty) {
        final lastSoldMedId = cart.items.last.medicine.id;
        ref.read(promotedMedicineIdProvider.notifier).state = lastSoldMedId;
      }
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(batchesForSellingStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);
      ref.read(saleSuccessResetNotifierProvider.notifier).state++;

      if (mounted) {
        _isCartExpanded.value = false;

        // Show polished transaction completed animation & Next Transaction modal (§8, §9, §10)
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => _TransactionSuccessDialog(
            sale: sale,
            onNextTransaction: () {
              Navigator.pop(ctx);
              // Fresh session, focus search and open keyboard (§10)
              _refocusSearch();
            },
          ),
        );

        _refocusSearch();
      }
    } catch (e) {
      if (mounted) {
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('insufficient stock') ||
            errStr.contains('not enough stock')) {
          _showInsufficientStockDialog();
        } else {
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
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sellSearchFocusTriggerProvider, (prev, next) {
      if (next > 0) {
        _refocusSearch();
      }
    });

    // Reset incomplete cart and Recent Medicines quantities when leaving Sell Medicine (§4, §5)
    ref.listen<int>(primaryNavIndexProvider, (prev, next) {
      if (prev == 1 && next != 1) {
        final cart = ref.read(cartProvider);
        if (cart.items.isNotEmpty && !cart.isCompletingSale) {
          ref.read(cartProvider.notifier).resetSession();
        }
        ref.read(saleSuccessResetNotifierProvider.notifier).state++;
        _searchDebounceTimer?.cancel();
        _searchController.clear();
        ref.read(sellSearchQueryProvider.notifier).state = '';
        _batchSearchDebounceTimer?.cancel();
        _batchSearchController.clear();
        ref.read(sellBatchSearchQueryProvider.notifier).state = '';
      }
    });

    final hasCartItems = ref.watch(
      cartProvider.select((c) => c.items.isNotEmpty),
    );
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        // Clear session undo & incomplete cart when leaving screen (§4, §5, §35)
        ref.read(cartProvider.notifier).clearUndoHistory();
        final cart = ref.read(cartProvider);
        if (cart.items.isNotEmpty && !cart.isCompletingSale) {
          ref.read(cartProvider.notifier).resetSession();
        }
        ref.read(saleSuccessResetNotifierProvider.notifier).state++;
        _searchDebounceTimer?.cancel();
        _searchController.clear();
        ref.read(sellSearchQueryProvider.notifier).state = '';
        _batchSearchDebounceTimer?.cancel();
        _batchSearchController.clear();
        ref.read(sellBatchSearchQueryProvider.notifier).state = '';
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: AppColors.background,
        body: SafeArea(
          bottom: false,
          child: GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            behavior: HitTestBehavior.translucent,
            child: Stack(
              children: [
                Column(
                  children: [
                    // -----------------------------------------------------------
                    // SEARCH MODE PILL TOGGLE (MEDICINE VS BATCH SEARCH)
                    // -----------------------------------------------------------
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFF1D4ED8,
                          ), // Premium clean blue outer background
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF1D4ED8)
                                  .withValues(alpha: 0.28),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                key: const ValueKey('tab_search_medicine'),
                                onTap: () {
                                  if (_searchMode != _SellSearchMode.medicine) {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _searchMode = _SellSearchMode.medicine;
                                    });
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          if (mounted)
                                            _searchFocusNode.requestFocus();
                                        });
                                  }
                                },
                                child: Container(
                                  decoration: BoxDecoration(
                                    color:
                                        _searchMode == _SellSearchMode.medicine
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(18),
                                    border:
                                        _searchMode == _SellSearchMode.medicine
                                        ? Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.45,
                                            ),
                                            width: 1.2,
                                          )
                                        : Border.all(
                                            color: Colors.transparent,
                                            width: 1.2,
                                          ),
                                    boxShadow:
                                        _searchMode == _SellSearchMode.medicine
                                        ? [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.12,
                                              ),
                                              blurRadius: 4,
                                              offset: const Offset(0, 1.5),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  alignment: Alignment.center,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        LucideIcons.pill,
                                        size: 15,
                                        color:
                                            _searchMode ==
                                                _SellSearchMode.medicine
                                            ? Colors.white
                                            : Colors.white.withValues(
                                                alpha: 0.80,
                                              ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Medicine Search',
                                        style: GoogleFonts.outfit(
                                          fontSize: 13,
                                          fontWeight:
                                              _searchMode ==
                                                  _SellSearchMode.medicine
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color:
                                              _searchMode ==
                                                  _SellSearchMode.medicine
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.85,
                                                ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: GestureDetector(
                                key: const ValueKey('tab_search_batch'),
                                onTap: () {
                                  if (_searchMode != _SellSearchMode.batch) {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _searchMode = _SellSearchMode.batch;
                                    });
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          if (mounted)
                                            _batchSearchFocusNode
                                                .requestFocus();
                                        });
                                  }
                                },
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: _searchMode == _SellSearchMode.batch
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(18),
                                    border: _searchMode == _SellSearchMode.batch
                                        ? Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.45,
                                            ),
                                            width: 1.2,
                                          )
                                        : Border.all(
                                            color: Colors.transparent,
                                            width: 1.2,
                                          ),
                                    boxShadow:
                                        _searchMode == _SellSearchMode.batch
                                        ? [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.12,
                                              ),
                                              blurRadius: 4,
                                              offset: const Offset(0, 1.5),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  alignment: Alignment.center,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        LucideIcons.barcode,
                                        size: 15,
                                        color:
                                            _searchMode == _SellSearchMode.batch
                                            ? Colors.white
                                            : Colors.white.withValues(
                                                alpha: 0.80,
                                              ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Batch Search',
                                        style: GoogleFonts.outfit(
                                          fontSize: 13,
                                          fontWeight:
                                              _searchMode ==
                                                  _SellSearchMode.batch
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color:
                                              _searchMode ==
                                                  _SellSearchMode.batch
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.85,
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
                      ),
                    ),

                    // -----------------------------------------------------------
                    // ACTIVE SEARCH FIELD
                    // -----------------------------------------------------------
                    if (_searchMode == _SellSearchMode.medicine)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: SearchInputField(
                          key: const ValueKey('sell_medicine_search_bar'),
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          autoFocus: true,
                          hintText: 'Type medicine, strength, or company...',
                          onChanged: _onSearchChanged,
                          onClear: () {
                            _searchDebounceTimer?.cancel();
                            ref.read(sellSearchQueryProvider.notifier).state =
                                '';
                            _refocusSearch();
                          },
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: SearchInputField(
                          key: const ValueKey('sell_batch_search_bar'),
                          controller: _batchSearchController,
                          focusNode: _batchSearchFocusNode,
                          autoFocus: true,
                          hintText: 'Type batch number or medicine...',
                          onChanged: _onBatchSearchChanged,
                          onClear: () {
                            _batchSearchDebounceTimer?.cancel();
                            ref
                                    .read(sellBatchSearchQueryProvider.notifier)
                                    .state =
                                '';
                            _refocusSearch();
                          },
                        ),
                      ),

                    // -----------------------------------------------------------
                    // ACTIVE RESULTS LIST
                    // -----------------------------------------------------------
                    Expanded(
                      child: _searchMode == _SellSearchMode.medicine
                          ? _SearchResultsListView(
                              onSell: _onSellPressed,
                              onOpenSellingSheet: _openDedicatedSellingSection,
                              bottomInset: bottomInset,
                              hasCartItems: hasCartItems,
                            )
                          : _BatchSearchResultsListView(
                              bottomInset: bottomInset,
                              hasCartItems: hasCartItems,
                              onSellBatch: _onDirectSellBatch,
                              onOpenSellingSheet: _openDedicatedSellingSection,
                            ),
                    ),
                  ],
                ),

                // -----------------------------------------------------------
                // FLOATING / STICKY CART PRESENTATION ABOVE NAV BAR (§4, §15)
                // -----------------------------------------------------------
                if (hasCartItems)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: bottomInset + 12,
                    child: _FloatingStickyCart(
                      isExpandedNotifier: _isCartExpanded,
                      onCompleteSale: _handleCompleteSale,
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
// MEDICINE RESULT CARD WITH UNIT/SHEET SELECTOR & LOCAL QUANTITY (§1, §2)
// -------------------------------------------------------------

class _MedicineSellCard extends ConsumerStatefulWidget {
  final MedicineWithStock item;
  final void Function(MedicineWithStock med, double qty, String sellingMode)
  onSell;
  final void Function(MedicineWithStock med, {String? matchedBatchNumber})?
  onOpenSellingSheet;
  final String searchQuery;

  const _MedicineSellCard({
    super.key,
    required this.item,
    required this.onSell,
    this.onOpenSellingSheet,
    this.searchQuery = '',
  });

  @override
  ConsumerState<_MedicineSellCard> createState() => _MedicineSellCardState();
}

class _MedicineSellCardState extends ConsumerState<_MedicineSellCard> {
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final med = item.medicine;

    // Temporary Cart Reservation calculation (§2, §3)
    final cart = ref.watch(cartProvider);
    final double reservedBaseUnits = cart.items
        .where((i) => i.medicine.id == med.id)
        .fold(
          0.0,
          (sum, i) =>
              sum +
              (i.sellingMode == 'sheets' && i.medicine.unitsPerSheet > 1
                  ? i.quantity * i.medicine.unitsPerSheet
                  : i.quantity),
        );
    final double availableUnits = math.max(
      0.0,
      item.totalStock - reservedBaseUnits,
    );
    final isOut = availableUnits <= 0;
    final isLow = availableUnits > 0 && availableUnits <= med.minStockThreshold;

    final unitsPerSheet = med.unitsPerSheet > 0 ? med.unitsPerSheet : 1;
    final unitPrice = item.unitSellingPrice;
    final sheetPrice = unitPrice * unitsPerSheet;

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TactileCard(
          onTap: () {
            widget.onOpenSellingSheet?.call(item);
          },
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          borderRadius: AppRadii.lg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row 1: Name, Strength, Placement Chip
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: med.isPrescriptionRequired
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF10B981),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                med.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (widget.searchQuery.isNotEmpty &&
                            item.batches.any(
                              (b) => b.batchNumber.toLowerCase().contains(
                                widget.searchQuery.toLowerCase().trim(),
                              ),
                            )) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.cyanSoft,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Matched Batch',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: PlacementChip(
                      placement: med.placement,
                      medicineName: med.name,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Row 2: Stock Level & Price Display (Requirement 12)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  Text(
                    'Total Units: ${availableUnits.toInt()}',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: isOut
                          ? AppColors.outOfStock
                          : (isLow
                                ? AppColors.lowStock
                                : const Color(0xFF10B981)),
                    ),
                  ),
                  Text(
                    unitsPerSheet > 1
                        ? '₹${unitPrice.toStringAsFixed(2)} / unit • ₹${sheetPrice.toStringAsFixed(2)} / sheet'
                        : '₹${unitPrice.toStringAsFixed(2)} / unit',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Row 3: Primary Action: SELECT BATCH & SELL (§4A)
              SizedBox(
                width: double.infinity,
                height: 42,
                child: ElevatedButton.icon(
                  key: ValueKey('btn_open_batch_sell_${med.id}'),
                  onPressed: isOut
                      ? null
                      : () {
                          widget.onOpenSellingSheet?.call(item);
                        },
                  icon: const Icon(LucideIcons.packageCheck, size: 17),
                  label: Text(
                    isOut ? 'OUT OF STOCK' : 'SELECT BATCH & SELL',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isOut
                        ? AppColors.surfaceElevated
                        : AppColors.primary,
                    foregroundColor: isOut ? AppColors.textMuted : Colors.white,
                    elevation: isOut ? 0 : 2,
                    shadowColor: AppColors.primary.withValues(alpha: 0.3),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// STICKY CART BAR & EXPANDABLE DRAWER (§3, §4, §15)
// -------------------------------------------------------------

class _FloatingStickyCart extends ConsumerStatefulWidget {
  final ValueNotifier<bool> isExpandedNotifier;
  final VoidCallback onCompleteSale;

  const _FloatingStickyCart({
    required this.isExpandedNotifier,
    required this.onCompleteSale,
  });

  @override
  ConsumerState<_FloatingStickyCart> createState() =>
      _FloatingStickyCartState();
}

class _FloatingStickyCartState extends ConsumerState<_FloatingStickyCart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _isFirstEntrance = true;

  // Entrance animations (soft droplet pop-in with settle)
  late final Animation<double> _entranceFade;
  late final Animation<Offset> _entranceSlide;
  late final Animation<double> _entranceScaleX;
  late final Animation<double> _entranceScaleY;

  // Update animations (subtle liquid droplet compression & wobble)
  late final Animation<double> _updateScaleX;
  late final Animation<double> _updateScaleY;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );

    // Entrance setup: soft droplet scale-in + gentle settle
    _entranceFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.65, curve: Curves.easeOut),
    );
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0.0, 0.04),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _entranceScaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.88,
          end: 1.025,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 52,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.025,
          end: 0.992,
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.992,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 20,
      ),
    ]).animate(_controller);

    _entranceScaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.84,
          end: 1.035,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 52,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.035,
          end: 0.988,
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.988,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 20,
      ),
    ]).animate(_controller);

    // Update wobble setup:
    // normal -> slightly shrink/compress -> soft wobble/bounce -> settle smoothly into final position
    _updateScaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.00,
          end: 1.025,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 25,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.025,
          end: 0.985,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.985,
          end: 1.005,
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.005,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 15,
      ),
    ]).animate(_controller);

    _updateScaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.00,
          end: 0.94,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 25,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.94,
          end: 1.028,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.028,
          end: 0.995,
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.995,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 15,
      ),
    ]).animate(_controller);

    // Initial entrance animation
    _isFirstEntrance = true;
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Listen for cart item additions or quantity increments while cart is mounted
    ref.listen<CartState>(cartProvider, (prev, next) {
      if (prev != null && next.items.isNotEmpty) {
        final prevUnits = prev.items.fold<double>(
          0.0,
          (sum, i) => sum + i.quantity,
        );
        final nextUnits = next.items.fold<double>(
          0.0,
          (sum, i) => sum + i.quantity,
        );
        if (nextUnits > prevUnits) {
          _isFirstEntrance = false;
          _controller.forward(from: 0.0);
        }
      }
    });

    final cart = ref.watch(cartProvider);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final scaleX = _isFirstEntrance
            ? _entranceScaleX.value
            : _updateScaleX.value;
        final scaleY = _isFirstEntrance
            ? _entranceScaleY.value
            : _updateScaleY.value;
        final opacity = _isFirstEntrance ? _entranceFade.value : 1.0;
        final slide = _isFirstEntrance ? _entranceSlide.value : Offset.zero;

        return Transform.translate(
          offset: Offset(0, slide.dy * 120),
          child: Transform.scale(
            scaleX: scaleX,
            scaleY: scaleY,
            alignment: Alignment.bottomCenter,
            child: Opacity(opacity: opacity.clamp(0.0, 1.0), child: child),
          ),
        );
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.isExpandedNotifier,
        builder: (context, isExpanded, child) {
          return RepaintBoundary(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              decoration: BoxDecoration(
                color: AppColors.primaryDark,
                borderRadius: BorderRadius.circular(AppRadii.xl),
                boxShadow: AppShadows.elevated,
                border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Expanded Items List (§3)
                  if (isExpanded) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Current Cart (${cart.itemCount} items)',
                            style: GoogleFonts.outfit(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () async {
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.xl,
                                        ),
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
                                            'Clear Cart?',
                                            style: GoogleFonts.outfit(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 18,
                                            ),
                                          ),
                                        ],
                                      ),
                                      content: Text(
                                        'Are you sure you want to remove all items from the cart?',
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        ElevatedButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.error,
                                            foregroundColor: Colors.white,
                                          ),
                                          child: const Text('Confirm'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    HapticFeedback.mediumImpact();
                                    ref.read(cartProvider.notifier).clearCart();
                                    widget.isExpandedNotifier.value = false;
                                  }
                                },
                                child: Text(
                                  'Clear',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: AppColors.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: () =>
                                    widget.isExpandedNotifier.value = false,
                                icon: const Icon(
                                  LucideIcons.chevronDown,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                tooltip: 'Collapse',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white24, height: 1),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.35,
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        physics: const BouncingScrollPhysics(),
                        itemCount: cart.items.length,
                        separatorBuilder: (context, index) =>
                            const Divider(color: Colors.white12, height: 1),
                        itemBuilder: (context, index) {
                          final item = cart.items[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.medicine.name,
                                        style: GoogleFonts.outfit(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        '${item.quantity.toInt()} ${item.sellingMode}'
                                        '${(item.sheetQuantity > 0 || item.unitQuantity > 0) ? " (${item.sheetQuantity} sht + ${item.unitQuantity} unt)" : ""}'
                                        '${item.batchNumber != null ? " • Batch: ${item.batchNumber}" : ""}'
                                        ' @ ₹${item.unitPrice.toStringAsFixed(2)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  CurrencyUtils.format(item.subtotal),
                                  style: GoogleFonts.outfit(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: const Icon(
                                    LucideIcons.trash2,
                                    color: AppColors.error,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    ref
                                        .read(cartProvider.notifier)
                                        .removeItem(
                                          item.medicine.id,
                                          item.explicitBatchId,
                                          sellingMode: item.sellingMode,
                                        );
                                    if (cart.items.length <= 1) {
                                      widget.isExpandedNotifier.value = false;
                                    }
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const Divider(color: Colors.white24, height: 1),
                  ],

                  // Collapsed Bottom Bar
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => widget.isExpandedNotifier.value =
                                !widget.isExpandedNotifier.value,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    isExpanded
                                        ? LucideIcons.chevronDown
                                        : LucideIcons.shoppingCart,
                                    color: Colors.white,
                                    size: 18,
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
                                          Text(
                                            '${cart.itemCount} item${cart.itemCount > 1 ? 's' : ''} in cart',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: Colors.white70,
                                            ),
                                          ),
                                          if (cart.items.any(
                                            (i) => i
                                                .medicine
                                                .isPrescriptionRequired,
                                          )) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 5,
                                                    vertical: 1,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFEF4444)
                                                    .withValues(alpha: 0.25),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFEF4444,
                                                  ),
                                                  width: 0.8,
                                                ),
                                              ),
                                              child: Text(
                                                'H1 DRUG',
                                                style: GoogleFonts.inter(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: const Color(
                                                    0xFFFCA5A5,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        CurrencyUtils.format(cart.grandTotal),
                                        style: GoogleFonts.outfit(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                          letterSpacing: -0.5,
                                        ),
                                      ),
                                      if (cart.hasDiscountApplied ||
                                          cart.hasTaxApplied)
                                        Text(
                                          [
                                            if (cart.hasTaxApplied)
                                              'Tax: ${cart.appliedTaxFormatted}',
                                            if (cart.hasDiscountApplied)
                                              'Disc: ${cart.appliedDiscountFormatted}',
                                          ].join(' • '),
                                          style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            color: AppColors.cyanVibrant,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton(
                          onPressed: cart.isCompletingSale
                              ? null
                              : widget.onCompleteSale,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.cyanVibrant,
                            foregroundColor: AppColors.primaryDark,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                            elevation: 0,
                          ),
                          child: cart.isCompletingSale
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  'COMPLETE SALE',
                                  style: GoogleFonts.outfit(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// -------------------------------------------------------------
// MISSING SELLING PRICES DIALOG (0-RUPEE MEDICINES PRICE ENTRY)
// -------------------------------------------------------------

class MissingSellingPricesDialog extends StatefulWidget {
  final List<Medicine> medicines;

  const MissingSellingPricesDialog({
    super.key,
    required this.medicines,
  });

  @override
  State<MissingSellingPricesDialog> createState() =>
      _MissingSellingPricesDialogState();
}

class _MissingSellingPricesDialogState
    extends State<MissingSellingPricesDialog> {
  final Map<int, double> _enteredPrices = {};

  bool get _isAllPricesValid {
    if (_enteredPrices.length < widget.medicines.length) return false;
    for (final med in widget.medicines) {
      final p = _enteredPrices[med.id];
      if (p == null || p <= 0) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.medicines.length;
    final maxDialogHeight = MediaQuery.sizeOf(context).height * 0.75;

    return Dialog(
      key: const Key('dialog_missing_selling_prices'),
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        side: const BorderSide(color: AppColors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: maxDialogHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.cyanSoft,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      LucideIcons.tag,
                      color: AppColors.cyanVibrant,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Set Selling Prices',
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$count ${count == 1 ? "medicine has" : "medicines have"} ₹0 selling price. Set prices before completing sale.',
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
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.divider),
              const SizedBox(height: 12),

              // Scrollable List of Medicines with 0 price
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    children: [
                      for (int i = 0; i < widget.medicines.length; i++) ...[
                        _MedicinePriceEntryRow(
                          key: ValueKey('price_entry_row_${widget.medicines[i].id}'),
                          medicine: widget.medicines[i],
                          onPriceChanged: (price) {
                            setState(() {
                              if (price != null && price > 0) {
                                _enteredPrices[widget.medicines[i].id] = price;
                              } else {
                                _enteredPrices.remove(widget.medicines[i].id);
                              }
                            });
                          },
                        ),
                        if (i < widget.medicines.length - 1)
                          const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.divider),
              const SizedBox(height: 16),

              // Action Buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('btn_cancel_missing_selling_prices'),
                      onPressed: () => Navigator.pop(context, null),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: const BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        'CANCEL',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      key: const Key('btn_save_missing_selling_prices'),
                      onPressed: _isAllPricesValid
                          ? () => Navigator.pop(context, _enteredPrices)
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.textOnPrimary,
                        disabledBackgroundColor:
                            AppColors.primary.withValues(alpha: 0.25),
                        disabledForegroundColor:
                            AppColors.textMuted,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                        elevation: 0,
                      ),
                      child: Text(
                        _isAllPricesValid
                            ? 'SAVE & CONTINUE SALE'
                            : 'ENTER ALL PRICES TO CONTINUE',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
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

class _MedicinePriceEntryRow extends StatefulWidget {
  final Medicine medicine;
  final ValueChanged<double?> onPriceChanged;

  const _MedicinePriceEntryRow({
    super.key,
    required this.medicine,
    required this.onPriceChanged,
  });

  @override
  State<_MedicinePriceEntryRow> createState() => _MedicinePriceEntryRowState();
}

class _MedicinePriceEntryRowState extends State<_MedicinePriceEntryRow> {
  late final TextEditingController _sheetController;
  late final TextEditingController _unitController;
  bool _isInternalUpdating = false;

  @override
  void initState() {
    super.initState();
    final initialUnit =
        widget.medicine.sellingPrice > 0 ? widget.medicine.sellingPrice : null;
    final initialSheet =
        (initialUnit != null && widget.medicine.unitsPerSheet > 1)
            ? (initialUnit * widget.medicine.unitsPerSheet)
            : null;

    _unitController = TextEditingController(
      text: initialUnit != null ? _formatNum(initialUnit) : '',
    );
    _sheetController = TextEditingController(
      text: initialSheet != null ? _formatNum(initialSheet) : '',
    );

    if (initialUnit != null && initialUnit > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPriceChanged(initialUnit);
      });
    }
  }

  @override
  void dispose() {
    _sheetController.dispose();
    _unitController.dispose();
    super.dispose();
  }

  String _formatNum(double val) {
    if (val <= 0) return '';
    if ((val * 100).truncateToDouble() == val * 100) {
      if (val == val.toInt().toDouble()) {
        return val.toInt().toString();
      }
      return val.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
    }
    return val.toStringAsFixed(2);
  }

  void _onSheetChanged(String val) {
    if (_isInternalUpdating) return;
    final trimmed = val.trim();
    if (trimmed.isEmpty) {
      _isInternalUpdating = true;
      _unitController.clear();
      _isInternalUpdating = false;
      widget.onPriceChanged(null);
      return;
    }
    final sheetPrice = double.tryParse(trimmed);
    if (sheetPrice != null && sheetPrice > 0) {
      final unitsPerSheet =
          widget.medicine.unitsPerSheet > 0 ? widget.medicine.unitsPerSheet : 1;
      final unitPrice = sheetPrice / unitsPerSheet;
      _isInternalUpdating = true;
      _unitController.text = _formatNum(unitPrice);
      _isInternalUpdating = false;
      widget.onPriceChanged(unitPrice);
    } else {
      widget.onPriceChanged(null);
    }
  }

  void _onUnitChanged(String val) {
    if (_isInternalUpdating) return;
    final trimmed = val.trim();
    if (trimmed.isEmpty) {
      _isInternalUpdating = true;
      _sheetController.clear();
      _isInternalUpdating = false;
      widget.onPriceChanged(null);
      return;
    }
    final unitPrice = double.tryParse(trimmed);
    if (unitPrice != null && unitPrice > 0) {
      if (widget.medicine.unitsPerSheet > 1) {
        final sheetPrice = unitPrice * widget.medicine.unitsPerSheet;
        _isInternalUpdating = true;
        _sheetController.text = _formatNum(sheetPrice);
        _isInternalUpdating = false;
      }
      widget.onPriceChanged(unitPrice);
    } else {
      widget.onPriceChanged(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.medicine;
    final isUnitsOnly = med.soldAs == 'units' || med.unitsPerSheet <= 1;

    return Container(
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
              Expanded(
                child: Text(
                  med.name,
                  style: GoogleFonts.outfit(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (med.strength.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.cyanSoft,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: Text(
                    med.strength,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.cyanVibrant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            isUnitsOnly
                ? 'Individual Units (1 unit)'
                : 'Strip / Sheet (${med.unitsPerSheet} units per sheet)',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          if (isUnitsOnly) ...[
            TextFormField(
              key: Key('input_price_unit_${med.id}'),
              controller: _unitController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              onChanged: _onUnitChanged,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                labelText: 'Selling Price per Unit (₹) *',
                labelStyle: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
                prefixText: '₹ ',
                prefixStyle: const TextStyle(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                isDense: true,
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  borderSide:
                      const BorderSide(color: AppColors.primary, width: 1.5),
                ),
              ),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: Key('input_price_sheet_${med.id}'),
                    controller: _sheetController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}')),
                    ],
                    onChanged: _onSheetChanged,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Price / Sheet (₹)',
                      labelStyle: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                      prefixText: '₹ ',
                      prefixStyle: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide:
                            const BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide:
                            const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide: const BorderSide(
                            color: AppColors.primary, width: 1.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    key: Key('input_price_unit_${med.id}'),
                    controller: _unitController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}')),
                    ],
                    onChanged: _onUnitChanged,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Price / Unit (₹)',
                      labelStyle: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                      prefixText: '₹ ',
                      prefixStyle: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide:
                            const BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide:
                            const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        borderSide: const BorderSide(
                            color: AppColors.primary, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Entering either price automatically calculates the other (${med.unitsPerSheet} units/sheet).',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// COMPLETE SALE CONFIRMATION DIALOG WITH OPTIONAL PATIENT INFO (§20-§27)
// -------------------------------------------------------------

class _CompleteSaleConfirmationDialog extends ConsumerStatefulWidget {
  final CartState cart;
  final AppDatabase db;

  const _CompleteSaleConfirmationDialog({required this.cart, required this.db});

  @override
  ConsumerState<_CompleteSaleConfirmationDialog> createState() =>
      _CompleteSaleConfirmationDialogState();
}

class _CompleteSaleConfirmationDialogState
    extends ConsumerState<_CompleteSaleConfirmationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _patientNameController = TextEditingController();
  final _patientMobileController = TextEditingController();
  final _doctorNameController = TextEditingController();
  late final TextEditingController _overallDiscountController;
  late final TextEditingController _finalTotalController;
  double _taxPercent = 0.0;
  double _overallDiscountPercent = 0.0;

  List<Patient> _recommendations = [];
  Timer? _searchDebounce;
  bool _isLoadingRecommendations = false;

  List<Doctor> _doctorRecommendations = [];
  Timer? _doctorSearchDebounce;
  bool _isLoadingDoctorRecommendations = false;
  bool _isDoctorLocked = false;
  bool _isConfirming = false;

  @override
  void initState() {
    super.initState();
    _taxPercent = widget.cart.overallTaxPercent.clamp(0.0, 100.0);
    _overallDiscountPercent = widget.cart.overallDiscountPercent.clamp(
      0.0,
      100.0,
    );
    _overallDiscountController = TextEditingController(
      text: _overallDiscountPercent > 0
          ? (_overallDiscountPercent.truncateToDouble() ==
                    _overallDiscountPercent
                ? _overallDiscountPercent.toInt().toString()
                : _overallDiscountPercent.toString())
          : '',
    );
    _finalTotalController = TextEditingController(
      text: widget.cart.grandTotal.toStringAsFixed(2),
    );

    // Initialize persistent doctor lock state (§3, §4, §18)
    final locked = ref.read(lockedDoctorProvider);
    if (locked.isLocked && locked.doctorName.isNotEmpty) {
      _isDoctorLocked = true;
      _doctorNameController.text = locked.doctorName;
    } else {
      ref.read(lockedDoctorProvider.notifier).loadFuture.then((_) {
        if (mounted) {
          final updated = ref.read(lockedDoctorProvider);
          if (updated.isLocked && updated.doctorName.isNotEmpty) {
            setState(() {
              _isDoctorLocked = true;
              _doctorNameController.text = updated.doctorName;
            });
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _doctorSearchDebounce?.cancel();
    _patientNameController.dispose();
    _patientMobileController.dispose();
    _doctorNameController.dispose();
    _overallDiscountController.dispose();
    _finalTotalController.dispose();
    super.dispose();
  }

  double get baseItemsTotal => widget.cart.subtotal;
  double get medicineDiscountsTotal => widget.cart.medicineDiscountsTotal;
  double get subtotalAfterMedicineDiscounts =>
      math.max(0.0, baseItemsTotal - medicineDiscountsTotal);
  double get activeOverallDiscountPercent =>
      _overallDiscountPercent.clamp(0.0, 100.0);
  double get liveOverallDiscountAmount =>
      subtotalAfterMedicineDiscounts * (activeOverallDiscountPercent / 100);
  double get netSubtotalAfterAllDiscounts =>
      math.max(0.0, subtotalAfterMedicineDiscounts - liveOverallDiscountAmount);
  double get activeTaxPercent => _taxPercent.clamp(0.0, 100.0);
  double get liveTaxAmount =>
      netSubtotalAfterAllDiscounts * (activeTaxPercent / 100);
  double get liveGrandTotal =>
      math.max(0.0, netSubtotalAfterAllDiscounts + liveTaxAmount);
  double get totalDiscountsCombined =>
      medicineDiscountsTotal + liveOverallDiscountAmount;

  void _onPatientNameChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.isNotEmpty) {
      _searchDebounce = Timer(const Duration(milliseconds: 150), () async {
        setState(() => _isLoadingRecommendations = true);
        final list = await widget.db.searchPatients(query, limit: 4);
        if (mounted) {
          setState(() {
            _recommendations = list;
            _isLoadingRecommendations = false;
          });
        }
      });
    } else {
      if (_recommendations.isNotEmpty && mounted) {
        setState(() => _recommendations = []);
      }
    }
  }

  void _onPatientMobileChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.isNotEmpty) {
      _searchDebounce = Timer(const Duration(milliseconds: 150), () async {
        setState(() => _isLoadingRecommendations = true);
        final list = await widget.db.searchPatients(query, limit: 4);
        if (mounted) {
          setState(() {
            _recommendations = list;
            _isLoadingRecommendations = false;
          });
        }
      });
    } else {
      if (_recommendations.isNotEmpty && mounted) {
        setState(() => _recommendations = []);
      }
    }
  }

  void _onDoctorNameChanged(String value) {
    if (_isDoctorLocked) return;
    _doctorSearchDebounce?.cancel();
    final query = value.trim();
    if (query.isNotEmpty) {
      _doctorSearchDebounce = Timer(
        const Duration(milliseconds: 150),
        () async {
          setState(() => _isLoadingDoctorRecommendations = true);
          final list = await widget.db.searchDoctors(query, limit: 4);
          if (mounted) {
            setState(() {
              _doctorRecommendations = list;
              _isLoadingDoctorRecommendations = false;
            });
          }
        },
      );
    } else {
      if (_doctorRecommendations.isNotEmpty && mounted) {
        setState(() => _doctorRecommendations = []);
      }
    }
  }

  void _selectPatient(Patient p) {
    setState(() {
      _patientNameController.text = p.name;
      if (p.mobile != null && p.mobile!.isNotEmpty) {
        _patientMobileController.text = p.mobile!;
      }
      // Doctor is completely decoupled from patient profile
      _recommendations = [];
    });
  }

  void _selectDoctor(Doctor d) {
    setState(() {
      _doctorNameController.text = d.name;
      _doctorRecommendations = [];
    });
  }

  Future<void> _handleConfirm() async {
    if (_isConfirming) return;
    if (!_formKey.currentState!.validate()) return;
    _isConfirming = true;

    try {
      final pName = _patientNameController.text.trim().isNotEmpty
          ? _patientNameController.text.trim()
          : null;
      final pMobile = _patientMobileController.text.trim().isNotEmpty
          ? _patientMobileController.text.trim()
          : null;
      final enteredDoctorName = _doctorNameController.text.trim().isNotEmpty
          ? _doctorNameController.text.trim()
          : null;
      final lockedState = ref.read(lockedDoctorProvider);
      final dName =
          enteredDoctorName ??
          (lockedState.isLocked && lockedState.doctorName.isNotEmpty
              ? lockedState.doctorName
              : null);
      final hasH1Medicine = widget.cart.items.any(
        (item) => item.medicine.isPrescriptionRequired,
      );

      if (hasH1Medicine && (dName == null || dName.trim().isEmpty)) {
        final proceedWithoutDoctor = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.lg),
            ),
            backgroundColor: AppColors.surface,
            title: Row(
              children: [
                const Icon(
                  LucideIcons.alertTriangle,
                  color: AppColors.error,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Schedule H1 Warning',
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.error,
                    ),
                  ),
                ),
              ],
            ),
            content: Text(
              'The selected medicine is classified as Schedule H1 / Prescription drug, and the prescribed doctor\'s details have not been entered.\n\nDo you want to proceed with this sale without doctor details?',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
                height: 1.4,
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, false),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                ),
                child: Text(
                  'Go Back / Add Doctor Details',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                ),
                child: Text(
                  'Confirm Sale',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        );

        if (!mounted) return;
        if (proceedWithoutDoctor != true) {
          return;
        }
      }

      final customTotal =
          double.tryParse(_finalTotalController.text.trim()) ?? liveGrandTotal;
      final safeTotal = math.max(0.0, customTotal);

      if (!mounted) return;

      Navigator.pop<
        ({
          String? patientName,
          String? patientMobile,
          String? doctorName,
          double? finalTotal,
          double overallDiscountPercent,
          double totalDiscountAmount,
          double taxAmount,
        })
      >(context, (
        patientName: pName,
        patientMobile: pMobile,
        doctorName: dName,
        finalTotal: safeTotal,
        overallDiscountPercent: activeOverallDiscountPercent,
        totalDiscountAmount: totalDiscountsCombined,
        taxAmount: liveTaxAmount,
      ));
    } finally {
      if (mounted) _isConfirming = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<LockedDoctorState>(lockedDoctorProvider, (previous, next) {
      if (next.isLocked && next.doctorName.isNotEmpty && !_isDoctorLocked) {
        setState(() {
          _isDoctorLocked = true;
          _doctorNameController.text = next.doctorName;
        });
      } else if (!next.isLocked && _isDoctorLocked) {
        setState(() {
          _isDoctorLocked = false;
        });
      }
    });

    final hasH1Medicine = widget.cart.items.any(
      (item) => item.medicine.isPrescriptionRequired,
    );

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Complete Sale',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w700,
                          fontSize: 20,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          LucideIcons.x,
                          size: 20,
                          color: AppColors.textSecondary,
                        ),
                        onPressed: () => Navigator.pop(context, null),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // H1 Drug Warning Banner (§1)
                  if (hasH1Medicine) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.errorBg,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.error, width: 1.5),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            LucideIcons.alertTriangle,
                            color: AppColors.error,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "H1 Drug Available — Doctor's Name Optional",
                                  style: GoogleFonts.outfit(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.error,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Schedule H1 / Prescription medicine. You can enter the doctor details or proceed without them.',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.error.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Optional Patient Information Section Header (§20)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          LucideIcons.userCheck,
                          size: 14,
                          color: AppColors.primaryDark,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Optional Information (Patient / Doctor)',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 1. Patient Name with Autocomplete (§20, §24, §25)
                  TextFormField(
                    controller: _patientNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Patient Name (Optional)',
                      hintText: 'Search or enter name',
                      prefixIcon: const Icon(LucideIcons.user, size: 18),
                      suffixIcon: _isLoadingRecommendations
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : null,
                    ),
                    onChanged: _onPatientNameChanged,
                  ),

                  // Compact patient autocomplete suggestions (Max 4 visible §25)
                  if (_recommendations.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 145),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3),
                        ),
                        boxShadow: AppShadows.soft,
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _recommendations.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, color: AppColors.border),
                        itemBuilder: (context, idx) {
                          final p = _recommendations[idx];
                          return InkWell(
                            onTap: () => _selectPatient(p),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    LucideIcons.user,
                                    size: 14,
                                    color: AppColors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        if (p.mobile != null &&
                                            p.mobile!.isNotEmpty)
                                          Text(
                                            p.mobile!,
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    LucideIcons.chevronRight,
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
                  ],
                  const SizedBox(height: 10),

                  // 2. Mobile Number with Autocomplete (§20, §21)
                  TextFormField(
                    controller: _patientMobileController,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Mobile Number (Optional)',
                      hintText: 'e.g. 9876543210',
                      prefixIcon: Icon(LucideIcons.phone, size: 18),
                    ),
                    onChanged: _onPatientMobileChanged,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty)
                        return null; // Optional
                      final trimmed = v
                          .trim()
                          .replaceAll(' ', '')
                          .replaceAll('-', '');
                      if (trimmed.length < 10) {
                        return 'Enter a valid 10-digit mobile number';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),

                  // 3. Doctor's Name with Autocomplete and Lock Control
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _doctorNameController,
                          textCapitalization: TextCapitalization.words,
                          readOnly: _isDoctorLocked,
                          decoration: InputDecoration(
                            labelText: _isDoctorLocked
                                ? "Doctor's Name (Locked 🔒)"
                                : (hasH1Medicine
                                      ? "Prescribed Doctor's Name (Optional)"
                                      : "Doctor's Name (Optional)"),
                            hintText: 'Search or enter doctor',
                            prefixIcon: const Icon(
                              LucideIcons.stethoscope,
                              size: 18,
                            ),
                            fillColor: _isDoctorLocked
                                ? AppColors.primarySoft
                                : null,
                            filled: _isDoctorLocked,
                            suffixIcon: _isLoadingDoctorRecommendations
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          onChanged: _onDoctorNameChanged,
                          validator: (v) => null,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: _isDoctorLocked
                            ? 'Unlock Doctor'
                            : 'Lock Doctor for Transaction',
                        child: InkWell(
                          onTap: () {
                            if (_isDoctorLocked) {
                              // User explicitly requested unlock (§3, §18)
                              setState(() => _isDoctorLocked = false);
                              ref
                                  .read(lockedDoctorProvider.notifier)
                                  .setLock(false, '');
                            } else {
                              // Lock doctor for transaction & across subsequent sessions (§3, §4)
                              final name = _doctorNameController.text.trim();
                              if (name.isNotEmpty) {
                                setState(() {
                                  _isDoctorLocked = true;
                                  _doctorRecommendations = [];
                                });
                                ref
                                    .read(lockedDoctorProvider.notifier)
                                    .setLock(true, name);
                              }
                            }
                          },
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          child: Container(
                            height: 48,
                            width: 48,
                            decoration: BoxDecoration(
                              color: _isDoctorLocked
                                  ? AppColors.primarySoft
                                  : AppColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(
                                color: _isDoctorLocked
                                    ? AppColors.primary
                                    : AppColors.border,
                                width: _isDoctorLocked ? 1.5 : 1.0,
                              ),
                            ),
                            child: Icon(
                              _isDoctorLocked
                                  ? LucideIcons.lock
                                  : LucideIcons.unlock,
                              size: 18,
                              color: _isDoctorLocked
                                  ? AppColors.primary
                                  : AppColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Compact doctor autocomplete suggestions (Max 4 visible)
                  if (!_isDoctorLocked &&
                      _doctorRecommendations.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 145),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3),
                        ),
                        boxShadow: AppShadows.soft,
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _doctorRecommendations.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, color: AppColors.border),
                        itemBuilder: (context, idx) {
                          final d = _doctorRecommendations[idx];
                          return InkWell(
                            onTap: () => _selectDoctor(d),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    LucideIcons.stethoscope,
                                    size: 14,
                                    color: AppColors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      d.name,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const Icon(
                                    LucideIcons.chevronRight,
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
                  ],
                  const SizedBox(height: 14),

                  // Optional Overall Bill Discount (%) Input
                  TextFormField(
                    controller: _overallDiscountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Overall Bill Discount (%) (Optional)',
                      hintText: 'e.g. 5 or 10',
                      prefixIcon: const Icon(LucideIcons.percent, size: 18),
                      suffixText: '%',
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    onChanged: (val) {
                      final parsed = double.tryParse(val.trim()) ?? 0.0;
                      setState(() {
                        _overallDiscountPercent = parsed.clamp(0.0, 100.0);
                        _finalTotalController.text = liveGrandTotal
                            .toStringAsFixed(2);
                      });
                    },
                    validator: (val) {
                      if (val != null && val.trim().isNotEmpty) {
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed < 0 || parsed > 100) {
                          return 'Enter a percentage between 0 and 100';
                        }
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),

                  // Cart summary box with zero-floor live billing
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${widget.cart.itemCount} items in cart',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              CurrencyUtils.format(liveGrandTotal),
                              style: GoogleFonts.outfit(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ],
                        ),
                        if (medicineDiscountsTotal > 0 ||
                            activeOverallDiscountPercent > 0 ||
                            activeTaxPercent > 0) ...[
                          const SizedBox(height: 6),
                          const Divider(height: 1, color: AppColors.border),
                          const SizedBox(height: 6),
                          if (medicineDiscountsTotal > 0) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Original Items Total',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                Text(
                                  '₹${baseItemsTotal.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Medicine-wise Discounts',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.success,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '-₹${medicineDiscountsTotal.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.success,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                          ],
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Subtotal after medicine discounts',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              Text(
                                '₹${subtotalAfterMedicineDiscounts.toStringAsFixed(2)}',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          if (activeOverallDiscountPercent > 0) ...[
                            const SizedBox(height: 3),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Overall Bill Discount (${activeOverallDiscountPercent.toStringAsFixed(activeOverallDiscountPercent.truncateToDouble() == activeOverallDiscountPercent ? 0 : 1)}%)',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.success,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '-₹${liveOverallDiscountAmount.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.success,
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (activeTaxPercent > 0) ...[
                            const SizedBox(height: 3),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'GST/Tax (${activeTaxPercent.toStringAsFixed(activeTaxPercent.truncateToDouble() == activeTaxPercent ? 0 : 1)}%)',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                Text(
                                  '+₹${liveTaxAmount.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Editable Final Total Amount to Charge Field
                  Container(
                    padding: const EdgeInsets.all(12),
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
                            Expanded(
                              child: Text(
                                'Final Total to Charge',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () {
                                _finalTotalController.text = liveGrandTotal
                                    .toStringAsFixed(2);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    LucideIcons.rotateCcw,
                                    size: 12,
                                    color: AppColors.primaryDark,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Reset (₹${liveGrandTotal.toStringAsFixed(2)})',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _finalTotalController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryDark,
                          ),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(
                              LucideIcons.indianRupee,
                              size: 18,
                              color: AppColors.primaryDark,
                            ),
                            hintText: 'Enter final total amount',
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                              borderSide: const BorderSide(
                                color: AppColors.primary,
                                width: 2,
                              ),
                            ),
                          ),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) {
                              return 'Enter the final total amount';
                            }
                            final parsed = double.tryParse(val.trim());
                            if (parsed == null) {
                              return 'Enter a valid numeric amount';
                            }
                            if (parsed < 0) {
                              return 'Total amount cannot be negative';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'You can customize the final total charged (discounts/special customer pricing). Medicine stock deductions remain accurate.',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Action buttons
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, null),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _handleConfirm,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.md),
                          ),
                        ),
                        child: Text(
                          'Confirm Sale',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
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
// POLISHED TRANSACTION SUCCESS MODAL WITH ANIMATED CHECKMARK (§8, §9, §10)
// -------------------------------------------------------------

class TransactionSuccessDialog extends ConsumerStatefulWidget {
  final Sale sale;
  final VoidCallback onNextTransaction;

  const TransactionSuccessDialog({
    super.key,
    required this.sale,
    required this.onNextTransaction,
  });

  @override
  ConsumerState<TransactionSuccessDialog> createState() =>
      _TransactionSuccessDialogState();
}

typedef _TransactionSuccessDialog = TransactionSuccessDialog;

class _TransactionSuccessDialogState
    extends ConsumerState<TransactionSuccessDialog>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _checkAnimation;
  bool _isPrinting = false;
  bool _isSharing = false;
  bool _isSendingSms = false;
  bool _isSendingWhatsApp = false;
  String? _customerMobile;

  @override
  void initState() {
    super.initState();
    _customerMobile = widget.sale.patientMobile?.trim();
    WidgetsBinding.instance.addObserver(this);
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _scaleAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.0, 0.6, curve: Curves.elasticOut),
    );
    _checkAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.4, 1.0, curve: Curves.easeOutCubic),
    );
    _animController.forward();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) {
        if (_isPrinting) setState(() => _isPrinting = false);
        if (_isSharing) setState(() => _isSharing = false);
        if (_isSendingSms) setState(() => _isSendingSms = false);
        if (_isSendingWhatsApp) setState(() => _isSendingWhatsApp = false);
      }
    }
  }

  Future<void> _handlePrintReceipt() async {
    if (_isPrinting) return;
    setState(() => _isPrinting = true);
    try {
      final db = ref.read(databaseProvider);
      final store = await db.getSettings();
      final items = await (db.select(
        db.saleItems,
      )..where((t) => t.saleId.equals(widget.sale.id))).get();
      final service = BackupExportService(db);
      await service.printSaleReceiptPdf(
        store: store,
        sale: widget.sale,
        items: items,
      );
    } catch (e, st) {
      AppDiagnosticsLogger.log(
        category: AppErrorCategory.serviceLoading,
        message: 'Print receipt error: $e',
        stackTrace: st.toString(),
        context: 'sell_medicine._handlePrintReceipt',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isPrinting = false);
      }
    }
  }

  Future<void> _handleShareReceipt() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final db = ref.read(databaseProvider);
      final store = await db.getSettings();
      final items = await (db.select(
        db.saleItems,
      )..where((t) => t.saleId.equals(widget.sale.id))).get();
      final service = BackupExportService(db);
      await service.shareSaleReceiptPdf(
        store: store,
        sale: widget.sale,
        items: items,
      );
    } catch (e, st) {
      AppDiagnosticsLogger.log(
        category: AppErrorCategory.serviceLoading,
        message: 'Share receipt error: $e',
        stackTrace: st.toString(),
        context: 'sell_medicine._handleShareReceipt',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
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
        if (mobile == null || mobile.trim().isEmpty) {
          return;
        }
        _customerMobile = mobile.trim();
        try {
          final db = ref.read(databaseProvider);
          await (db.update(db.sales)..where((t) => t.id.equals(widget.sale.id)))
              .write(SalesCompanion(patientMobile: Value(_customerMobile)));
        } catch (_) {}
      }

      final db = ref.read(databaseProvider);
      final store = await db.getSettings();
      final items = await (db.select(
        db.saleItems,
      )..where((t) => t.saleId.equals(widget.sale.id))).get();

      final service = BackupExportService(db);
      final success = await service.sendSaleReceiptSms(
        store: store,
        sale: widget.sale,
        items: items,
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
    } catch (e, st) {
      AppDiagnosticsLogger.log(
        category: AppErrorCategory.serviceLoading,
        message: 'SMS receipt error: $e',
        stackTrace: st.toString(),
        context: 'sell_medicine._handleSendSmsReceipt',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('SMS error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSendingSms = false);
      }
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
        if (mobile == null || mobile.trim().isEmpty) {
          return;
        }
        _customerMobile = mobile.trim();
        try {
          final db = ref.read(databaseProvider);
          await (db.update(db.sales)..where((t) => t.id.equals(widget.sale.id)))
              .write(SalesCompanion(patientMobile: Value(_customerMobile)));
        } catch (_) {}
      }

      final db = ref.read(databaseProvider);
      final store = await db.getSettings();
      final items = await (db.select(
        db.saleItems,
      )..where((t) => t.saleId.equals(widget.sale.id))).get();

      final service = BackupExportService(db);
      final success = await service.shareSaleReceiptWhatsApp(
        store: store,
        sale: widget.sale,
        items: items,
        mobileNumber: mobile,
      );

      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'WhatsApp could not be opened or is not installed.',
            ),
            backgroundColor: AppColors.error,
            action: SnackBarAction(
              label: 'Share via...',
              textColor: Colors.white,
              onPressed: () => _handleShareReceipt(),
            ),
          ),
        );
      }
    } catch (e, st) {
      AppDiagnosticsLogger.log(
        category: AppErrorCategory.serviceLoading,
        message: 'WhatsApp receipt error: $e',
        stackTrace: st.toString(),
        context: 'sell_medicine._handleSendWhatsAppReceipt',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('WhatsApp error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSendingWhatsApp = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (mounted) {
          if (_isPrinting) setState(() => _isPrinting = false);
          if (_isSharing) setState(() => _isSharing = false);
          if (_isSendingSms) setState(() => _isSendingSms = false);
          if (_isSendingWhatsApp) setState(() => _isSendingWhatsApp = false);
        }
      },
      child: Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        backgroundColor: AppColors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Smooth animated tick circle (§8)
                ScaleTransition(
                  scale: _scaleAnimation,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: const BoxDecoration(
                      color: AppColors.success,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x3310B981),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: FadeTransition(
                      opacity: _checkAnimation,
                      child: const Icon(
                        LucideIcons.check,
                        color: Colors.white,
                        size: 40,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                Text(
                  'Transaction Completed',
                  style: GoogleFonts.outfit(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Invoice: ${widget.sale.invoiceNumber}',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),

                // Amount summary card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: AppColors.primaryLight.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Amount Paid',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        CurrencyUtils.format(widget.sale.grandTotal),
                        style: GoogleFonts.outfit(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Action 1: PRINT RECEIPT button (§5)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_print_receipt_completed_sale'),
                    onPressed: _isPrinting ? null : _handlePrintReceipt,
                    icon: _isPrinting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primaryDark,
                            ),
                          )
                        : const Icon(
                            LucideIcons.printer,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                    label: Text(
                      _isPrinting ? 'PREPARING RECEIPT...' : 'PRINT RECEIPT',
                      style: GoogleFonts.outfit(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(
                        color: AppColors.primaryDark,
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Action 1B: SHARE RECEIPT button (§6)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_share_receipt_completed_sale'),
                    onPressed: _isSharing ? null : _handleShareReceipt,
                    icon: _isSharing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primaryDark,
                            ),
                          )
                        : const Icon(
                            LucideIcons.share2,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                    label: Text(
                      _isSharing ? 'PREPARING RECEIPT...' : 'SHARE RECEIPT',
                      style: GoogleFonts.outfit(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(
                        color: AppColors.primaryDark,
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Action 1C: SMS RECEIPT button
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_sms_receipt_completed_sale'),
                    onPressed: _isSendingSms ? null : _handleSendSmsReceipt,
                    icon: _isSendingSms
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primaryDark,
                            ),
                          )
                        : const Icon(
                            LucideIcons.messageSquare,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                    label: Text(
                      _isSendingSms ? 'OPENING SMS...' : 'SEND SMS RECEIPT',
                      style: GoogleFonts.outfit(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(
                        color: AppColors.primaryDark,
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Action 1D: WHATSAPP RECEIPT button
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_whatsapp_receipt_completed_sale'),
                    onPressed:
                        _isSendingWhatsApp ? null : _handleSendWhatsAppReceipt,
                    icon: _isSendingWhatsApp
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF25D366),
                            ),
                          )
                        : const Icon(
                            LucideIcons.messageCircle,
                            size: 18,
                            color: Color(0xFF25D366),
                          ),
                    label: Text(
                      _isSendingWhatsApp
                          ? 'OPENING WHATSAPP...'
                          : 'SHARE ON WHATSAPP',
                      style: GoogleFonts.outfit(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: const Color(0xFF15803D),
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(
                        color: Color(0xFF25D366),
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Action 2: NEXT TRANSACTION button (§5, §10)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    key: const ValueKey('btn_next_transaction'),
                    onPressed: widget.onNextTransaction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryDark,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      elevation: 2,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          LucideIcons.arrowRight,
                          size: 18,
                          color: AppColors.cyanVibrant,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'NEXT TRANSACTION',
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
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
// ISOLATED SEARCH RESULTS LIST (§28-§32, §38-§40)
// Prevents full-screen rebuilds on typing; preserves 120 Hz smoothness

class _SearchResultsListView extends ConsumerStatefulWidget {
  final void Function(
    MedicineWithStock medWithStock,
    double qty,
    String sellingMode,
  )
  onSell;
  final void Function(MedicineWithStock med, {String? matchedBatchNumber})
  onOpenSellingSheet;
  final double bottomInset;
  final bool hasCartItems;

  const _SearchResultsListView({
    required this.onSell,
    required this.onOpenSellingSheet,
    required this.bottomInset,
    required this.hasCartItems,
  });

  @override
  ConsumerState<_SearchResultsListView> createState() =>
      _SearchResultsListViewState();
}

class _SearchResultsListViewState
    extends ConsumerState<_SearchResultsListView> {
  List<MedicineWithStock>? _cachedList;

  @override
  Widget build(BuildContext context) {
    final searchQuery = ref.watch(sellSearchQueryProvider);
    final medicinesAsync = ref.watch(sellMedicinesStreamProvider);

    // Keep cached list active while new stream emits to completely eliminate
    // any spinner flash, white refresh, or list destruction on every keystroke
    if (medicinesAsync.hasValue) {
      _cachedList = medicinesAsync.value;
    }

    if (_cachedList == null && medicinesAsync.isLoading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    if (medicinesAsync.hasError && _cachedList == null) {
      return Center(
        child: Text('Error loading medicines: ${medicinesAsync.error}'),
      );
    }

    final list = _cachedList ?? const <MedicineWithStock>[];
    final currentType = searchQuery.isEmpty ? 'recent' : 'search';

    if (list.isEmpty) {
      return EmptyStateView(
        icon: LucideIcons.searchX,
        title: searchQuery.isNotEmpty
            ? 'No Matching Medicines'
            : 'No Best-Selling Recommendations Yet',
        description: searchQuery.isNotEmpty
            ? 'No medicine found in database for "$searchQuery".'
            : 'Complete sales to see your top 20 best-selling medicines from the last 7 days recommended here.',
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 140),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.0, 0.015),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      child: ListView.builder(
        key: ValueKey('med_results_$currentType'),
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          widget.hasCartItems
              ? (widget.bottomInset + 120)
              : (widget.bottomInset + 24),
        ),
        physics: const BouncingScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: list.length,
        itemBuilder: (context, index) {
          final item = list[index];
          return _MedicineSellCard(
            key: ValueKey('med_sell_${item.medicine.id}'),
            item: item,
            onSell: widget.onSell,
            onOpenSellingSheet: widget.onOpenSellingSheet,
            searchQuery: searchQuery,
          );
        },
      ),
    );
  }
}

// -------------------------------------------------------------
// BATCH SEARCH RESULTS LIST (REQUIREMENT 1, 2, 4, 5)
// Primary batch-based selling workflow with direct batch selling
// -------------------------------------------------------------

class _BatchSearchResultsListView extends ConsumerStatefulWidget {
  final double bottomInset;
  final bool hasCartItems;
  final void Function(
    Medicine med,
    MedicineBatch batch,
    double qty, {
    String sellingMode,
  })
  onSellBatch;
  final void Function(MedicineWithStock med, {String? matchedBatchNumber})?
  onOpenSellingSheet;

  const _BatchSearchResultsListView({
    required this.bottomInset,
    required this.hasCartItems,
    required this.onSellBatch,
    this.onOpenSellingSheet,
  });

  @override
  ConsumerState<_BatchSearchResultsListView> createState() =>
      _BatchSearchResultsListViewState();
}

class _BatchSearchResultsListViewState
    extends ConsumerState<_BatchSearchResultsListView> {
  List<({Medicine med, MedicineBatch batch})>? _cachedList;

  @override
  Widget build(BuildContext context) {
    final searchQuery = ref.watch(sellBatchSearchQueryProvider);
    final batchesAsync = ref.watch(batchesForSellingStreamProvider);

    if (batchesAsync.hasValue) {
      _cachedList = batchesAsync.value;
    }

    if (_cachedList == null && batchesAsync.isLoading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    if (batchesAsync.hasError && _cachedList == null) {
      return Center(
        child: Text('Error loading batches: ${batchesAsync.error}'),
      );
    }

    final list = _cachedList ?? const [];

    if (list.isEmpty) {
      return EmptyStateView(
        icon: LucideIcons.packageX,
        title: searchQuery.isNotEmpty
            ? 'No Matching Batches'
            : 'No Recommended Batches Yet',
        description: searchQuery.isNotEmpty
            ? 'No batch matching "$searchQuery" was found in inventory.'
            : 'Top-selling medicines from the past 7 days with available batches will appear here automatically.',
      );
    }

    return ListView.builder(
      key: const ValueKey('batch_search_results_list'),
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        widget.hasCartItems
            ? (widget.bottomInset + 120)
            : (widget.bottomInset + 24),
      ),
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: list.length,
      itemBuilder: (context, index) {
        final item = list[index];
        return _BatchSellCard(
          key: ValueKey('batch_sell_${item.batch.id}'),
          med: item.med,
          batch: item.batch,
          onSellBatch: widget.onSellBatch,
          onOpenSellingSheet: widget.onOpenSellingSheet,
        );
      },
    );
  }
}

class _BatchSellCard extends ConsumerStatefulWidget {
  final Medicine med;
  final MedicineBatch batch;
  final void Function(
    Medicine med,
    MedicineBatch batch,
    double qty, {
    String sellingMode,
  })
  onSellBatch;
  final void Function(MedicineWithStock med, {String? matchedBatchNumber})?
  onOpenSellingSheet;

  const _BatchSellCard({
    super.key,
    required this.med,
    required this.batch,
    required this.onSellBatch,
    this.onOpenSellingSheet,
  });

  @override
  ConsumerState<_BatchSellCard> createState() => _BatchSellCardState();
}

class _BatchSellCardState extends ConsumerState<_BatchSellCard> {
  int _quantity = 1;
  String _selectedUnit = 'units';
  late final TextEditingController _qtyController;
  late final FocusNode _qtyFocusNode;

  @override
  void initState() {
    super.initState();
    _qtyController = TextEditingController(text: '$_quantity');
    _qtyFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _qtyFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.med;
    final batch = widget.batch;

    // Cart reservation calculation for this specific batch
    final cart = ref.watch(cartProvider);
    final double reservedUnitsForBatch = cart.items
        .where(
          (i) =>
              i.explicitBatchId == batch.id ||
              (i.medicine.id == med.id && i.batchNumber == batch.batchNumber),
        )
        .fold(
          0.0,
          (sum, i) =>
              sum +
              (i.sellingMode == 'sheets' && i.medicine.unitsPerSheet > 1
                  ? i.quantity * i.medicine.unitsPerSheet
                  : i.quantity),
        );
    final double availableQuantity = math.max(
      0.0,
      batch.quantity - reservedUnitsForBatch,
    );
    final isOut = availableQuantity <= 0;
    final isLow =
        availableQuantity > 0 &&
        availableQuantity <= math.max(5.0, med.minStockThreshold);

    final bool canSellSheets = med.soldAs == 'sheets' && med.unitsPerSheet > 1;
    if (!canSellSheets && _selectedUnit == 'sheets') {
      _selectedUnit = 'units';
    }

    final int availableSheets = canSellSheets
        ? (availableQuantity / med.unitsPerSheet).floor()
        : 0;
    final int availableUnits = availableQuantity.toInt();

    final effectiveMax = isOut
        ? 0
        : (_selectedUnit == 'sheets' ? availableSheets : availableUnits);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isExpired = batch.expiryDate.isBefore(today);
    final daysToExpiry = batch.expiryDate.difference(now).inDays;
    final isNearExpiry = !isExpired && daysToExpiry <= 90;

    final unitPrice = med.sellingPrice > 0
        ? med.sellingPrice
        : batch.purchasePrice;
    final effectivePrice = _selectedUnit == 'sheets'
        ? (unitPrice * med.unitsPerSheet)
        : unitPrice;

    final stockColor = isOut
        ? AppColors.outOfStock
        : (isLow ? AppColors.lowStock : const Color(0xFF10B981));

    // Clamp current quantity if available reduced
    if (_quantity > effectiveMax && effectiveMax > 0) {
      _quantity = effectiveMax;
      if (!_qtyFocusNode.hasFocus) {
        _qtyController.text = '$_quantity';
      }
    } else if (_quantity < 1 && !isOut && effectiveMax > 0) {
      _quantity = 1;
      if (!_qtyFocusNode.hasFocus) {
        _qtyController.text = '$_quantity';
      }
    }

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TactileCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          borderRadius: AppRadii.lg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row 1: Medicine Name & Placement Chip
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: med.isPrescriptionRequired
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF10B981),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                med.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${med.strength.trim().isNotEmpty ? med.strength.trim() : "-"} • ${med.company.trim().isNotEmpty ? med.company.trim() : "-"}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (med.placement.trim().isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: PlacementChip(
                        placement: med.placement,
                        medicineName: med.name,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              // Row 2: Batch Badge, Expiry & Price
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.25),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              LucideIcons.barcode,
                              size: 13,
                              color: AppColors.primaryDark,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Batch: ${batch.batchNumber}',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isExpired
                            ? 'EXPIRED: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)}'
                            : 'Exp: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: (isNearExpiry || isExpired)
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isExpired
                              ? AppColors.error
                              : (isNearExpiry
                                    ? AppColors.warning
                                    : AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '₹${effectivePrice.toStringAsFixed(2)} / ${_selectedUnit == "sheets" ? "sheet" : "unit"}',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Row 3: Available Stock indicator with colors
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: stockColor,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _selectedUnit == 'sheets'
                            ? 'Available: $availableSheets sheets (${availableQuantity.toInt()} units)'
                            : (canSellSheets
                                  ? 'Available: ${availableQuantity.toInt()} units ($availableSheets sheets)'
                                  : 'Available: ${availableQuantity.toInt()} units'),
                        style: GoogleFonts.outfit(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: stockColor,
                        ),
                      ),
                    ],
                  ),
                  if (isExpired)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.errorBg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Expired',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.error,
                        ),
                      ),
                    )
                  else if (isOut)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.outOfStockBg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Out of Stock',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.outOfStock,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // Unit Selector: SHEET vs UNIT (only when medicine supports sheets)
              if (canSellSheets) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border, width: 0.8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          key: ValueKey('unit_toggle_sheet_${batch.id}'),
                          onTap: isOut
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _selectedUnit = 'sheets';
                                    _quantity = 1;
                                    _qtyController.text = '1';
                                  });
                                },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              color: _selectedUnit == 'sheets'
                                  ? const Color(0xFF1D4ED8)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: _selectedUnit == 'sheets'
                                  ? [
                                      BoxShadow(
                                        color: const Color(0xFF1D4ED8)
                                            .withValues(alpha: 0.25),
                                        blurRadius: 4,
                                        offset: const Offset(0, 1),
                                      ),
                                    ]
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  LucideIcons.layers,
                                  size: 13,
                                  color: _selectedUnit == 'sheets'
                                      ? Colors.white
                                      : AppColors.textSecondary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'SHEET (${med.unitsPerSheet} units)',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: _selectedUnit == 'sheets'
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: _selectedUnit == 'sheets'
                                        ? Colors.white
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: InkWell(
                          key: ValueKey('unit_toggle_unit_${batch.id}'),
                          onTap: isOut
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _selectedUnit = 'units';
                                    _quantity = 1;
                                    _qtyController.text = '1';
                                  });
                                },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              color: _selectedUnit == 'units'
                                  ? const Color(0xFF1D4ED8)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: _selectedUnit == 'units'
                                  ? [
                                      BoxShadow(
                                        color: const Color(0xFF1D4ED8)
                                            .withValues(alpha: 0.25),
                                        blurRadius: 4,
                                        offset: const Offset(0, 1),
                                      ),
                                    ]
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  LucideIcons.pill,
                                  size: 13,
                                  color: _selectedUnit == 'units'
                                      ? Colors.white
                                      : AppColors.textSecondary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'UNIT',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: _selectedUnit == 'units'
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: _selectedUnit == 'units'
                                        ? Colors.white
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Row 4: Quantity Stepper & Instant SELL Button
              Row(
                children: [
                  // Quantity Stepper
                  Container(
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 38,
                          ),
                          icon: const Icon(
                            LucideIcons.minus,
                            size: 15,
                            color: AppColors.textPrimary,
                          ),
                          onPressed: isOut || _quantity <= 1
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _quantity--;
                                    _qtyController.text = '$_quantity';
                                  });
                                },
                        ),
                        Container(
                          constraints: const BoxConstraints(minWidth: 42),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: IntrinsicWidth(
                            child: TextField(
                              key: ValueKey('input_qty_batch_${batch.id}'),
                              controller: _qtyController,
                              focusNode: _qtyFocusNode,
                              enabled: !isOut,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              textAlign: TextAlign.center,
                              showCursor: true,
                              cursorColor: AppColors.primary,
                              cursorWidth: 2.0,
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: isOut
                                    ? AppColors.textMuted
                                    : AppColors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                hintText: isOut ? '0' : '1',
                                hintStyle: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textMuted,
                                ),
                              ),
                              onTap: () {
                                _qtyController.selection = TextSelection(
                                  baseOffset: 0,
                                  extentOffset: _qtyController.text.length,
                                );
                              },
                              onChanged: (val) {
                                final parsed = int.tryParse(val.trim());
                                if (parsed != null) {
                                  if (parsed > effectiveMax &&
                                      effectiveMax > 0) {
                                    setState(() {
                                      _quantity = effectiveMax;
                                      _qtyController.text = '$_quantity';
                                      _qtyController.selection = TextSelection(
                                        baseOffset: 0,
                                        extentOffset:
                                            _qtyController.text.length,
                                      );
                                    });
                                  } else if (parsed >= 1) {
                                    _quantity = parsed;
                                  }
                                }
                              },
                              onSubmitted: (val) {
                                final parsed = int.tryParse(val.trim()) ?? 1;
                                final clamped = (parsed.clamp(
                                  1,
                                  math.max(1, effectiveMax),
                                )).toInt();
                                setState(() {
                                  _quantity = clamped;
                                  _qtyController.text = '$_quantity';
                                });
                                _qtyFocusNode.unfocus();
                              },
                            ),
                          ),
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 38,
                          ),
                          icon: const Icon(
                            LucideIcons.plus,
                            size: 15,
                            color: AppColors.textPrimary,
                          ),
                          onPressed: isOut || _quantity >= effectiveMax
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _quantity++;
                                    _qtyController.text = '$_quantity';
                                  });
                                },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  // SELL Action Button
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: ElevatedButton.icon(
                        key: ValueKey('btn_sell_batch_${batch.id}'),
                        onPressed: isOut || _quantity <= 0
                            ? null
                            : () {
                                final parsed =
                                    int.tryParse(_qtyController.text.trim()) ??
                                    _quantity;
                                final sellQty = (parsed.clamp(
                                  1,
                                  math.max(1, effectiveMax),
                                )).toInt();
                                if (sellQty <= 0) return;

                                widget.onSellBatch(
                                  med,
                                  batch,
                                  sellQty.toDouble(),
                                  sellingMode: _selectedUnit,
                                );
                                setState(() {
                                  _quantity = 1;
                                  _qtyController.text = '1';
                                });
                                _qtyFocusNode.unfocus();
                              },
                        icon: const Icon(LucideIcons.shoppingBag, size: 16),
                        label: Text(
                          isOut ? 'OUT OF STOCK' : 'SELL',
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isOut
                              ? AppColors.surfaceElevated
                              : AppColors.primary,
                          foregroundColor: isOut
                              ? AppColors.textMuted
                              : Colors.white,
                          elevation: isOut ? 0 : 2,
                          shadowColor: AppColors.primary.withValues(alpha: 0.3),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.md),
                          ),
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

class _CartClearedSuccessDialog extends StatefulWidget {
  const _CartClearedSuccessDialog();

  @override
  State<_CartClearedSuccessDialog> createState() =>
      _CartClearedSuccessDialogState();
}

class _CartClearedSuccessDialogState extends State<_CartClearedSuccessDialog>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _checkAnimation;
  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      duration: const Duration(milliseconds: 450),
      vsync: this,
    );
    _scaleAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutBack,
    );
    _checkAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.2, 1.0, curve: Curves.easeOut),
    );
    _animController.forward();

    _dismissTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).maybePop();
      }
    });
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40),
      child: InkWell(
        onTap: () => Navigator.of(context, rootNavigator: true).maybePop(),
        borderRadius: BorderRadius.circular(AppRadii.xl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ScaleTransition(
                scale: _scaleAnimation,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.error, width: 2.5),
                  ),
                  child: FadeTransition(
                    opacity: _checkAnimation,
                    child: const Icon(
                      LucideIcons.check,
                      color: AppColors.error,
                      size: 38,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'All items cleared',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
