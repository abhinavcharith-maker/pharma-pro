import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/services/error_recovery_service.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../stock_management/stock_management_screen.dart';
import 'widgets/dedicated_medicine_purchasing_sheet.dart';

export 'widgets/dedicated_medicine_purchasing_sheet.dart'
    show PurchaseCartItem, PurchaseQtyMode, DedicatedMedicinePurchasingSheet;

/// In-memory draft state preserved for backwards compatibility with test scenarios
class NewPurchaseDraftState {
  final SupplierSummary? selectedSupplier;
  final String supplierSearchText;
  final MedicineWithStock? selectedMedicine;
  final String medicineSearchText;
  final String quantity;
  final String purchaseRate;
  final String itemLineTotal;
  final List<PurchaseCartItem> cartItems;
  final String totalAmount;
  final String amountPaid;
  final String amountPending;
  final String notes;
  final bool isCreatingNewMedicine;
  final String newMedName;
  final String newMedStrength;
  final String newMedCompany;
  final String newMedPlacement;
  final String newMedUnitsPerSheet;
  final String newMedSellingPrice;
  final String newMedSoldAs;
  final PurchaseQtyMode qtyMode;

  const NewPurchaseDraftState({
    this.selectedSupplier,
    this.supplierSearchText = '',
    this.selectedMedicine,
    this.medicineSearchText = '',
    this.quantity = '',
    this.purchaseRate = '',
    this.itemLineTotal = '',
    this.cartItems = const [],
    this.totalAmount = '0.00',
    this.amountPaid = '0.00',
    this.amountPending = '0.00',
    this.notes = '',
    this.isCreatingNewMedicine = false,
    this.newMedName = '',
    this.newMedStrength = '',
    this.newMedCompany = '',
    this.newMedPlacement = '',
    this.newMedUnitsPerSheet = '',
    this.newMedSellingPrice = '',
    this.newMedSoldAs = 'units',
    this.qtyMode = PurchaseQtyMode.units,
  });

  NewPurchaseDraftState copyWith({
    SupplierSummary? selectedSupplier,
    String? supplierSearchText,
    MedicineWithStock? selectedMedicine,
    String? medicineSearchText,
    String? quantity,
    String? purchaseRate,
    String? itemLineTotal,
    List<PurchaseCartItem>? cartItems,
    String? totalAmount,
    String? amountPaid,
    String? amountPending,
    String? notes,
    bool? isCreatingNewMedicine,
    String? newMedName,
    String? newMedStrength,
    String? newMedCompany,
    String? newMedPlacement,
    String? newMedUnitsPerSheet,
    String? newMedSellingPrice,
    String? newMedSoldAs,
    PurchaseQtyMode? qtyMode,
  }) {
    return NewPurchaseDraftState(
      selectedSupplier: selectedSupplier ?? this.selectedSupplier,
      supplierSearchText: supplierSearchText ?? this.supplierSearchText,
      selectedMedicine: selectedMedicine ?? this.selectedMedicine,
      medicineSearchText: medicineSearchText ?? this.medicineSearchText,
      quantity: quantity ?? this.quantity,
      purchaseRate: purchaseRate ?? this.purchaseRate,
      itemLineTotal: itemLineTotal ?? this.itemLineTotal,
      cartItems: cartItems ?? this.cartItems,
      totalAmount: totalAmount ?? this.totalAmount,
      amountPaid: amountPaid ?? this.amountPaid,
      amountPending: amountPending ?? this.amountPending,
      notes: notes ?? this.notes,
      isCreatingNewMedicine:
          isCreatingNewMedicine ?? this.isCreatingNewMedicine,
      newMedName: newMedName ?? this.newMedName,
      newMedStrength: newMedStrength ?? this.newMedStrength,
      newMedCompany: newMedCompany ?? this.newMedCompany,
      newMedPlacement: newMedPlacement ?? this.newMedPlacement,
      newMedUnitsPerSheet: newMedUnitsPerSheet ?? this.newMedUnitsPerSheet,
      newMedSellingPrice: newMedSellingPrice ?? this.newMedSellingPrice,
      newMedSoldAs: newMedSoldAs ?? this.newMedSoldAs,
      qtyMode: qtyMode ?? this.qtyMode,
    );
  }
}

class SupplierPurchaseDraftsNotifier
    extends StateNotifier<Map<int, List<PurchaseCartItem>>> {
  SupplierPurchaseDraftsNotifier() : super({});

  List<PurchaseCartItem> getDraft(int supplierId) {
    return state[supplierId] ?? const [];
  }

  void saveDraft(int supplierId, List<PurchaseCartItem> items) {
    state = {...state, supplierId: List<PurchaseCartItem>.from(items)};
  }

  void clearDraft(int supplierId) {
    if (!state.containsKey(supplierId)) return;
    final updated = Map<int, List<PurchaseCartItem>>.from(state);
    updated.remove(supplierId);
    state = updated;
  }
}

final supplierPurchaseDraftsProvider =
    StateNotifierProvider<
      SupplierPurchaseDraftsNotifier,
      Map<int, List<PurchaseCartItem>>
    >((ref) => SupplierPurchaseDraftsNotifier());

final newPurchaseDraftProvider = StateProvider<NewPurchaseDraftState?>(
  (ref) => null,
);

/// Complete Purchase Workflow Screen (Redesigned with Sell Medicine as the UI/UX Reference)
/// Replaces the old "New Purchase Order" workflow completely (§1, §2, §3)
class NewPurchaseScreen extends ConsumerStatefulWidget {
  final SupplierSummary? initialSupplier;
  final List<PurchaseCartItem> cartItems;
  final String? pendingAiSessionId;
  final String? initialInvoiceNumber;
  final DateTime? initialPurchaseDate;

  const NewPurchaseScreen({
    super.key,
    this.initialSupplier,
    this.cartItems = const [],
    this.pendingAiSessionId,
    this.initialInvoiceNumber,
    this.initialPurchaseDate,
  });

  @override
  ConsumerState<NewPurchaseScreen> createState() => _NewPurchaseScreenState();
}

class _NewPurchaseScreenState extends ConsumerState<NewPurchaseScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ValueNotifier<bool> _isCartExpanded = ValueNotifier<bool>(false);

  Timer? _searchDebounceTimer;
  SupplierSummary? _selectedSupplier;
  final List<PurchaseCartItem> _cartItems = [];
  String? _draftInvoiceNumber;
  DateTime? _draftPurchaseDate;

  bool _isCommitting = false;

  @override
  void initState() {
    super.initState();
    _selectedSupplier = widget.initialSupplier;
    _draftInvoiceNumber = widget.initialInvoiceNumber?.trim().isNotEmpty == true
        ? widget.initialInvoiceNumber!.trim()
        : null;
    _draftPurchaseDate = widget.initialPurchaseDate != null
        ? DateTime(
            widget.initialPurchaseDate!.year,
            widget.initialPurchaseDate!.month,
            widget.initialPurchaseDate!.day,
          )
        : null;
    if (widget.cartItems.isNotEmpty) {
      _cartItems.addAll(widget.cartItems);
    } else if (_selectedSupplier != null) {
      // Resume unfinished purchase draft if available for this supplier (§2)
      final existingDraft = ref.read(
        supplierPurchaseDraftsProvider,
      )[_selectedSupplier!.supplier.id];
      if (existingDraft != null && existingDraft.isNotEmpty) {
        _cartItems.addAll(existingDraft);
      }
    }

    // Auto-focus search input upon entering Purchase screen (§3, §5)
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

  void _saveDraft() {
    if (_selectedSupplier != null) {
      ref
          .read(supplierPurchaseDraftsProvider.notifier)
          .saveDraft(_selectedSupplier!.supplier.id, _cartItems);
    }
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _isCartExpanded.dispose();
    super.dispose();
  }

  void _refocusSearch() {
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

  void _onSearchChanged(String val) {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        ref.read(purchaseSearchQueryProvider.notifier).state = val
            .trim()
            .toLowerCase();
      }
    });
  }

  void _openDedicatedPurchasingSection(MedicineWithStock medWithStock) {
    if (_selectedSupplier == null) {
      _showSelectSupplierPrompt();
      return;
    }

    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: math.min(MediaQuery.of(ctx).size.height * 0.88, 720),
          ),
          child: DedicatedMedicinePurchasingSheet(
            item: medWithStock,
            supplier: _selectedSupplier,
            isDialog: true,
            onAddToCart: (cartItem) {
              setState(() {
                _cartItems.add(cartItem);
              });
              _saveDraft();
              _searchDebounceTimer?.cancel();
              _searchController.clear();
              ref.read(purchaseSearchQueryProvider.notifier).state = '';
              _refocusSearch();
            },
          ),
        ),
      ),
    );
  }

  void _showSelectSupplierPrompt() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Please select a supplier before adding items to purchase.',
        ),
        backgroundColor: AppColors.warning,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openCreateNewMedicineSheet([String? initialName]) async {
    final newMedId = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 250),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      ),
      builder: (ctx) => AddMedicineModalSheet(initialName: initialName),
    );

    if (newMedId != null && mounted) {
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(activeMedicinesStreamProvider);
      ref.invalidate(purchaseMedicinesStreamProvider);

      final db = ref.read(databaseProvider);
      final newItem = await db.getMedicineWithStockById(newMedId);
      if (newItem != null && mounted) {
        _searchController.clear();
        ref.read(purchaseSearchQueryProvider.notifier).state = '';
        _openDedicatedPurchasingSection(newItem);
      }
    }
  }

  void _showClearCartConfirmation() {
    showDialog<void>(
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
              'Clear Purchase Draft?',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to clear the purchase draft and reset all entered items for ${_selectedSupplier?.supplier.name ?? "this supplier"}?',
          style: GoogleFonts.inter(
            fontSize: 14,
            color: AppColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() {
                _cartItems.clear();
                _draftInvoiceNumber = null;
                _draftPurchaseDate = null;
                _isCartExpanded.value = false;
              });
              if (_selectedSupplier != null) {
                ref
                    .read(supplierPurchaseDraftsProvider.notifier)
                    .clearDraft(_selectedSupplier!.supplier.id);
              }
              _searchController.clear();
              ref.read(purchaseSearchQueryProvider.notifier).state = '';
              _refocusSearch();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
  }

  double get _grandTotal => _cartItems.fold(0.0, (sum, i) => sum + i.lineTotal);

  Future<void> _handleConfirmOrder() async {
    if (_cartItems.isEmpty) return;
    if (_selectedSupplier == null) {
      _showSelectSupplierPrompt();
      return;
    }
    if (_isCommitting) return;
    if (!DebounceLock.acquire(
      'open_confirm_purchase_dialog',
      duration: const Duration(milliseconds: 1500),
    )) {
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();

    // Confirm Order Dialog as genuine centered modal dialog (§5)
    final paymentResult = await showDialog<
        ({
          double totalAmount,
          double paidAmount,
          String invoiceNumber,
          DateTime purchaseDate,
        })>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ConfirmPurchaseOrderDialog(
        supplier: _selectedSupplier!,
        totalAmount: _grandTotal,
        itemCount: _cartItems.length,
        initialInvoiceNumber: _draftInvoiceNumber,
        initialPurchaseDate: _draftPurchaseDate,
      ),
    );

    if (paymentResult == null) return;

    _draftInvoiceNumber = paymentResult.invoiceNumber;
    _draftPurchaseDate = paymentResult.purchaseDate;

    setState(() => _isCommitting = true);

    try {
      final db = ref.read(databaseProvider);
      final total = paymentResult.totalAmount;
      final paid = paymentResult.paidAmount;
      final pending = math.max(0.0, total - paid);
      final invoiceNumber = paymentResult.invoiceNumber;
      final purchaseDate = paymentResult.purchaseDate;

      final List<PurchaseItemEntry> purchaseEntries = [];

      for (final item in _cartItems) {
        final medId = item.medicine?.id ?? item.medicineId;
        if (medId == null) continue;
        final expDate =
            item.expiryDate ?? DateTime.now().add(const Duration(days: 365));
        purchaseEntries.add(
          PurchaseItemEntry(
            medicineId: medId,
            batchNumber: item.batchNumber,
            expiryDate: expDate,
            reminderDays: item.reminderMonths * 30,
            quantity: item.totalUnits,
            purchasePrice: item.unitRate,
            totalAmount: item.lineTotal,
            hsnCode: item.hsnCode,
            gstPercentage: item.gstPercentage,
          ),
        );
      }

      await db.recordMultiItemPurchaseTransaction(
        supplierId: _selectedSupplier!.supplier.id,
        invoiceNumber: invoiceNumber,
        items: purchaseEntries,
        totalAmount: total,
        amountPaid: paid,
        amountOwed: pending,
        purchaseDate: purchaseDate,
        notes: '',
      );

      // Clear draft since transaction successfully committed (§2, §18)
      if (_selectedSupplier != null) {
        ref
            .read(supplierPurchaseDraftsProvider.notifier)
            .clearDraft(_selectedSupplier!.supplier.id);
      }

      // Remove persisted pending AI invoice session once purchase is finalized
      if (widget.pendingAiSessionId != null) {
        await PendingAiInvoiceSessionStore.removeSession(
          db,
          widget.pendingAiSessionId!,
        );
        ref.invalidate(pendingAiSessionsProvider);
      }

      // Invalidate providers
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(medicinesWithStockStreamProvider);
      ref.invalidate(notificationCountsStreamProvider);
      ref.invalidate(unseenNotificationCountsStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);
      ref.invalidate(supplierSummariesStreamProvider);
      ref.invalidate(purchaseMedicinesStreamProvider);

      HapticFeedback.heavyImpact();

      if (mounted) {
        setState(() {
          _isCommitting = false;
          _cartItems.clear();
          _draftInvoiceNumber = null;
          _draftPurchaseDate = null;
          _isCartExpanded.value = false;
        });

        // Show Transaction Success Dialog (§14)
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => _PurchaseSuccessDialog(
            supplierName: _selectedSupplier!.supplier.name,
            totalAmount: total,
            paidAmount: paid,
            pendingAmount: pending,
            invoiceNumber: invoiceNumber,
            purchaseDate: purchaseDate,
            itemCount: purchaseEntries.length,
            onDismiss: () {
              Navigator.pop(ctx);
              if (mounted) {
                // Navigate directly to Supplier Management homepage upon successful purchase confirmation (Requirement 8)
                final router = GoRouter.maybeOf(context);
                if (router != null) {
                  router.go('/suppliers');
                } else {
                  Navigator.of(context).pop(true);
                }
              }
            },
          ),
        );
      }
    } catch (e, st) {
      AppDiagnosticsLogger.log(
        category: ErrorRecoveryService.categorize(e),
        message: 'Purchase commit error: $e',
        stackTrace: st.toString(),
        context: 'recordMultiItemPurchaseTransaction',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted && _isCommitting) {
        setState(() => _isCommitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final hasCartItems = _cartItems.isNotEmpty;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        _saveDraft();
      },
      child: Scaffold(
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
            onPressed: () {
              _saveDraft();
              context.pop();
            },
          ),
          title: Text(
            _selectedSupplier != null
                ? _selectedSupplier!.supplier.name
                : 'New Purchase Order',
            style: GoogleFonts.outfit(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          actions: [
            // + Create New Medicine quick action
            IconButton(
              onPressed: () => _openCreateNewMedicineSheet(),
              icon: const Icon(LucideIcons.plus, color: Colors.white, size: 22),
              tooltip: '+ Create New Medicine',
            ),
            // Clear Form button (shows dialog when cart has items or to reset)
            TextButton(
              key: const Key('btn_purchase_clear_form'),
              onPressed: _showClearCartConfirmation,
              child: Text(
                'Clear Form',
                style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            // Cart badge toggle
            Container(
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: IconButton(
                onPressed: () {
                  _isCartExpanded.value = !_isCartExpanded.value;
                },
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(
                      LucideIcons.shoppingCart,
                      size: 20,
                      color: Colors.white,
                    ),
                    if (_cartItems.isNotEmpty)
                      Positioned(
                        top: -6,
                        right: -6,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: AppColors.cyanVibrant,
                            shape: BoxShape.circle,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: Text(
                            '${_cartItems.length}',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          behavior: HitTestBehavior.translucent,
          child: Stack(
            children: [
              Column(
                children: [
                  // -----------------------------------------------------------
                  // 1. SUPPLIER BANNER / SELECTION CARD (§1)
                  // -----------------------------------------------------------
                  _buildSupplierHeaderBanner(),

                  // -----------------------------------------------------------
                  // 2. AUTO-FOCUSED SEARCH FIELD (§5)
                  // -----------------------------------------------------------
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Medicine Item',
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SearchInputField(
                          key: const ValueKey('purchase_medicine_search_bar'),
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          autoFocus: true,
                          hintText: 'Search Medicine *',
                          onChanged: _onSearchChanged,
                          onClear: () {
                            _searchDebounceTimer?.cancel();
                            ref
                                    .read(purchaseSearchQueryProvider.notifier)
                                    .state =
                                '';
                            _refocusSearch();
                          },
                        ),
                      ],
                    ),
                  ),

                  // -----------------------------------------------------------
                  // 3. HEADER INDICATING RECENT 10 VS SEARCH RESULTS (§4)
                  // -----------------------------------------------------------
                  const _PurchaseResultsHeader(),

                  // -----------------------------------------------------------
                  // 4. DATABASE-DRIVEN MEDICINES LIST
                  // -----------------------------------------------------------
                  Expanded(
                    child: _PurchaseMedicinesListView(
                      onSelectMedicine: _openDedicatedPurchasingSection,
                      onCreateNewMedicine: _openCreateNewMedicineSheet,
                      bottomInset: keyboardHeight + (hasCartItems ? 96 : 24),
                      hasCartItems: hasCartItems,
                    ),
                  ),
                ],
              ),

              // -----------------------------------------------------------
              // 5. FLOATING / STICKY PURCHASE CART (§3, §11, §12)
              // Adaptive to on-screen keyboard height
              // -----------------------------------------------------------
              if (hasCartItems)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  left: 16,
                  right: 16,
                  bottom: keyboardHeight > 0
                      ? keyboardHeight + 8
                      : math.max(bottomInset, 12),
                  child: _FloatingStickyPurchaseCart(
                    cartItems: _cartItems,
                    isExpandedNotifier: _isCartExpanded,
                    onRemoveItem: (index) {
                      setState(() {
                        _cartItems.removeAt(index);
                        if (_cartItems.isEmpty) {
                          _isCartExpanded.value = false;
                        }
                      });
                      _saveDraft();
                    },
                    onClearCart: _showClearCartConfirmation,
                    onConfirmOrder: _handleConfirmOrder,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSupplierHeaderBanner() {
    if (_selectedSupplier != null) {
      return const SizedBox.shrink();
    }

    // Unselected supplier state (e.g. if opened standalone without supplier)
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(
            LucideIcons.alertCircle,
            color: AppColors.warning,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Search Supplier *',
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: _showSupplierPickerSheet,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Select'),
          ),
        ],
      ),
    );
  }

  void _showSupplierPickerSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SupplierPickerModalSheet(
        onSelect: (supplier) {
          Navigator.pop(ctx);
          setState(() => _selectedSupplier = supplier);
        },
      ),
    );
  }
}

// -------------------------------------------------------------
// SEARCH RESULTS / RECENT HEADER (§4, §5)
// -------------------------------------------------------------

class _PurchaseResultsHeader extends ConsumerWidget {
  const _PurchaseResultsHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(purchaseSearchQueryProvider);
    final count =
        ref.watch(purchaseMedicinesStreamProvider).asData?.value.length ?? 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                query.isEmpty ? LucideIcons.history : LucideIcons.search,
                size: 13,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                query.isEmpty ? 'RECENT 10 MEDICINES' : 'SEARCH RESULTS',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          if (query.isNotEmpty)
            Text(
              '$count found',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// PURCHASE MEDICINES LIST VIEW (WITH RECENT 10 & EMPTY STATE §4, §5, §8)
// -------------------------------------------------------------

class _PurchaseMedicinesListView extends ConsumerStatefulWidget {
  final void Function(MedicineWithStock med) onSelectMedicine;
  final void Function([String? initialName]) onCreateNewMedicine;
  final double bottomInset;
  final bool hasCartItems;

  const _PurchaseMedicinesListView({
    required this.onSelectMedicine,
    required this.onCreateNewMedicine,
    required this.bottomInset,
    required this.hasCartItems,
  });

  @override
  ConsumerState<_PurchaseMedicinesListView> createState() =>
      _PurchaseMedicinesListViewState();
}

class _PurchaseMedicinesListViewState
    extends ConsumerState<_PurchaseMedicinesListView> {
  List<MedicineWithStock>? _cachedList;

  @override
  Widget build(BuildContext context) {
    final searchQuery = ref.watch(purchaseSearchQueryProvider);
    final medicinesAsync = ref.watch(purchaseMedicinesStreamProvider);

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

    // Empty State with "Create New Medicine Profile" (§8)
    if (list.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.packagePlus,
                  size: 36,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                searchQuery.isNotEmpty
                    ? 'No Matching Medicines'
                    : 'No Recent Medicines',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                searchQuery.isNotEmpty
                    ? 'No medicine found in database for "$searchQuery".'
                    : 'Create or search for a medicine profile to purchase stock.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                key: const Key('btn_create_new_medicine_profile'),
                onPressed: () => widget.onCreateNewMedicine(
                  searchQuery.isNotEmpty ? searchQuery : null,
                ),
                icon: const Icon(LucideIcons.plus, size: 18),
                label: Text(
                  'Create New Medicine Profile',
                  style: GoogleFonts.outfit(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 13,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      key: ValueKey(
        'purchase_med_list_${searchQuery.isEmpty ? "recent" : "search"}',
      ),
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
        return _MedicinePurchaseCard(
          key: ValueKey('med_purchase_${item.medicine.id}'),
          item: item,
          onBuy: () => widget.onSelectMedicine(item),
        );
      },
    );
  }
}

// -------------------------------------------------------------
// MEDICINE PURCHASE CARD (§3, §5, §6)
// -------------------------------------------------------------

class _MedicinePurchaseCard extends StatelessWidget {
  final MedicineWithStock item;
  final VoidCallback onBuy;

  const _MedicinePurchaseCard({
    super.key,
    required this.item,
    required this.onBuy,
  });

  @override
  Widget build(BuildContext context) {
    final med = item.medicine;
    final isSheets = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final ups = isSheets ? med.unitsPerSheet : 1;
    final sellingPrice = med.sellingPrice;
    final sheetSellingPrice = sellingPrice * ups;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TactileCard(
        onTap: onBuy,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        borderRadius: AppRadii.lg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Name, Strength, Company, Placement Chip
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(top: 6, right: 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: med.isPrescriptionRequired
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF10B981),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        med.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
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
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Row 2: Stock Level & Price Reference
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Stock: ${item.totalStock.toInt()} units',
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: item.totalStock <= 0
                        ? AppColors.outOfStock
                        : AppColors.primaryDark,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    isSheets
                        ? '₹${sellingPrice.toStringAsFixed(2)}/unit • ₹${sheetSellingPrice.toStringAsFixed(2)}/sheet'
                        : '₹${sellingPrice.toStringAsFixed(2)}/unit',
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Row 3: Primary Action: BUY (§4)
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton.icon(
                key: ValueKey('btn_buy_med_${med.id}'),
                onPressed: onBuy,
                icon: const Icon(LucideIcons.shoppingBag, size: 16),
                label: Text(
                  'BUY',
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    height: 1.1,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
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
// STICKY / FLOATING PURCHASE CART WITH ANIMATION (§11, §12)
// -------------------------------------------------------------

class _FloatingStickyPurchaseCart extends StatefulWidget {
  final List<PurchaseCartItem> cartItems;
  final ValueNotifier<bool> isExpandedNotifier;
  final void Function(int index) onRemoveItem;
  final VoidCallback onClearCart;
  final VoidCallback onConfirmOrder;

  const _FloatingStickyPurchaseCart({
    required this.cartItems,
    required this.isExpandedNotifier,
    required this.onRemoveItem,
    required this.onClearCart,
    required this.onConfirmOrder,
  });

  @override
  State<_FloatingStickyPurchaseCart> createState() =>
      _FloatingStickyPurchaseCartState();
}

class _FloatingStickyPurchaseCartState
    extends State<_FloatingStickyPurchaseCart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  late final Animation<double> _entranceFade;
  late final Animation<Offset> _entranceSlide;
  late final Animation<double> _scaleX;
  late final Animation<double> _scaleY;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );

    _entranceFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.65, curve: Curves.easeOut),
    );

    _entranceSlide = Tween<Offset>(
      begin: const Offset(0.0, 0.05),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _scaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.90,
          end: 1.025,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 55,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.025,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 45,
      ),
    ]).animate(_controller);

    _scaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.85,
          end: 1.035,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 55,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.035,
          end: 1.00,
        ).chain(CurveTween(curve: Curves.easeOutQuad)),
        weight: 45,
      ),
    ]).animate(_controller);

    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant _FloatingStickyPurchaseCart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cartItems.length != oldWidget.cartItems.length) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _totalAmount =>
      widget.cartItems.fold(0.0, (sum, i) => sum + i.lineTotal);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _entranceSlide.value.dy * 100),
          child: Transform.scale(
            scaleX: _scaleX.value,
            scaleY: _scaleY.value,
            alignment: Alignment.bottomCenter,
            child: Opacity(
              opacity: _entranceFade.value.clamp(0.0, 1.0),
              child: child,
            ),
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
                  // Expanded Items Drawer List (§12)
                  if (isExpanded) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Purchase Cart (${widget.cartItems.length} items)',
                            style: GoogleFonts.outfit(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: widget.onClearCart,
                            icon: const Icon(
                              LucideIcons.trash2,
                              size: 14,
                              color: AppColors.error,
                            ),
                            label: Text(
                              'Clear',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: Colors.white12),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.35,
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        physics: const BouncingScrollPhysics(),
                        itemCount: widget.cartItems.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final item = widget.cartItems[idx];
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.medicineName,
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Batch: ${item.batchNumber} • Exp: ${item.expiryDate != null ? IndianDateFormatter.formatMonthYear(item.expiryDate!) : '--'}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: Colors.white70,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Qty: ${item.formattedQuantityDisplay} • Rate: ${item.formattedRateDisplay}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: AppColors.cyanVibrant,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      CurrencyFormatter.format(item.lineTotal),
                                      style: GoogleFonts.outfit(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        LucideIcons.x,
                                        size: 16,
                                        color: Colors.white60,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () => widget.onRemoveItem(idx),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const Divider(height: 1, color: Colors.white12),
                  ],

                  // Sticky Bar Always Visible (§11, §12)
                  InkWell(
                    key: const Key('sticky_purchase_cart_bar'),
                    onTap: () {
                      widget.isExpandedNotifier.value = !isExpanded;
                    },
                    borderRadius: BorderRadius.circular(AppRadii.xl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              LucideIcons.shoppingCart,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '${widget.cartItems.length} items',
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      isExpanded
                                          ? LucideIcons.chevronDown
                                          : LucideIcons.chevronUp,
                                      size: 14,
                                      color: Colors.white70,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  CurrencyFormatter.format(_totalAmount),
                                  style: GoogleFonts.outfit(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            key: const Key('btn_purchase_confirm_order'),
                            onPressed: widget.onConfirmOrder,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.cyanVibrant,
                              foregroundColor: AppColors.primaryDark,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 11,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.md,
                                ),
                              ),
                            ),
                            child: Text(
                              'Confirm Order',
                              style: GoogleFonts.outfit(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ],
                      ),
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
// CONFIRM ORDER PAYMENT CONFIRMATION DIALOG (§5)
// -------------------------------------------------------------

/// Centered Modal Dialog for Purchase Order Confirmation (§5)
/// Replaces the bottom slide-up sheet with a genuine centered confirmation pop-up.
/// Total Amount and Paid Amount are editable.
/// Pending Amount is automatically calculated and displayed in RED.
class ConfirmPurchaseOrderDialog extends StatefulWidget {
  final SupplierSummary supplier;
  final double totalAmount;
  final int itemCount;
  final String? initialInvoiceNumber;
  final DateTime? initialPurchaseDate;

  const ConfirmPurchaseOrderDialog({
    super.key,
    required this.supplier,
    required this.totalAmount,
    required this.itemCount,
    this.initialInvoiceNumber,
    this.initialPurchaseDate,
  });

  @override
  State<ConfirmPurchaseOrderDialog> createState() =>
      _ConfirmPurchaseOrderDialogState();
}

class _ConfirmPurchaseOrderDialogState
    extends State<ConfirmPurchaseOrderDialog> {
  late final TextEditingController _invoiceNumberController;
  late final TextEditingController _totalController;
  late final TextEditingController _paidController;
  DateTime? _selectedPurchaseDate;
  bool _attemptedSubmit = false;

  @override
  void initState() {
    super.initState();
    _invoiceNumberController = TextEditingController(
      text: widget.initialInvoiceNumber?.trim() ?? '',
    );
    _selectedPurchaseDate = widget.initialPurchaseDate != null
        ? DateTime(
            widget.initialPurchaseDate!.year,
            widget.initialPurchaseDate!.month,
            widget.initialPurchaseDate!.day,
          )
        : null;
    _totalController = TextEditingController(
      text: widget.totalAmount.toStringAsFixed(2),
    );
    _paidController = TextEditingController(
      text: widget.totalAmount.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _invoiceNumberController.dispose();
    _totalController.dispose();
    _paidController.dispose();
    super.dispose();
  }

  String get _enteredInvoiceNumber => _invoiceNumberController.text.trim();

  String? get _invoiceError {
    if (_enteredInvoiceNumber.isEmpty) {
      return 'Please enter the invoice number';
    }
    return null;
  }

  String? get _purchaseDateError {
    if (_selectedPurchaseDate == null) {
      return 'Please select the purchase date';
    }
    return null;
  }

  Future<void> _pickPurchaseDate() async {
    final now = DateTime.now();
    final init = _selectedPurchaseDate ?? now;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !mounted) return;
    setState(() {
      _selectedPurchaseDate = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
      );
    });
  }

  double get _enteredTotal =>
      double.tryParse(_totalController.text.trim()) ?? 0.0;

  double get _enteredPaidAmount =>
      double.tryParse(_paidController.text.trim()) ?? 0.0;

  double get _pendingAmount =>
      math.max(0.0, _enteredTotal - _enteredPaidAmount);

  bool get _isFullyPaid => _pendingAmount <= 0.001;

  String? get _totalError {
    final t = double.tryParse(_totalController.text.trim());
    if (t == null || t < 0) {
      return 'Please enter a valid total amount';
    }
    return null;
  }

  String? get _paidError {
    final p = double.tryParse(_paidController.text.trim());
    if (p == null || p < 0) {
      return 'Please enter a valid paid amount';
    }
    if (p > _enteredTotal) {
      return 'Paid amount cannot exceed total bill amount';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row with Supplier Information (§1, §5)
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      LucideIcons.fileCheck2,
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
                          'Confirm Purchase Order',
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Supplier: ${widget.supplier.supplier.name} • ${widget.itemCount} items',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20),
                    color: AppColors.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Close',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 16),

              // 1. INVOICE NUMBER (MANDATORY)
              Text(
                'INVOICE NUMBER *',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('input_purchase_invoice_number'),
                controller: _invoiceNumberController,
                textCapitalization: TextCapitalization.characters,
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(LucideIcons.fileText, size: 17),
                  labelText: 'Enter Invoice Number *',
                  hintText: 'e.g. INV-2026-441',
                  errorText: _attemptedSubmit ? _invoiceError : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),

              // 2. PURCHASE DATE & TIME (MANDATORY)
              Text(
                'PURCHASE DATE *',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                key: const Key('btn_select_purchase_date_time'),
                onTap: _pickPurchaseDate,
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: InputDecorator(
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(LucideIcons.calendar, size: 17),
                    labelText: 'Enter Purchase Date *',
                    errorText: _attemptedSubmit ? _purchaseDateError : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    _selectedPurchaseDate != null
                        ? DateFormat(
                            'dd MMM yyyy',
                          ).format(_selectedPurchaseDate!)
                        : 'Tap to select purchase date',
                    key: const Key('txt_purchase_date_time'),
                    style: GoogleFonts.outfit(
                      fontSize: 14.5,
                      fontWeight: _selectedPurchaseDate != null
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _selectedPurchaseDate != null
                          ? AppColors.textPrimary
                          : AppColors.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // 3. TOTAL AMOUNT (EDITABLE) (§5)
              Text(
                'TOTAL AMOUNT (Editable)',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('input_purchase_total_amount'),
                controller: _totalController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '₹ ',
                  labelText: 'Enter Total Amount *',
                  errorText: _totalError,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),

              // 2. PAID AMOUNT (EDITABLE) (§5)
              Text(
                'PAID AMOUNT (Editable)',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              TextFormField(
                key: const Key('input_purchase_paid_amount'),
                controller: _paidController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '₹ ',
                  labelText: 'Enter Paid Amount *',
                  errorText: _paidError,
                  suffixIcon: IconButton(
                    icon: const Icon(LucideIcons.checkCheck, size: 18),
                    tooltip: 'Full Payment',
                    onPressed: () {
                      _paidController.text = _enteredTotal.toStringAsFixed(2);
                      setState(() {});
                    },
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),

              // 3. PENDING AMOUNT (AUTOMATICALLY CALCULATED IN RED) (§5)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _isFullyPaid
                      ? AppColors.successBg
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: _isFullyPaid
                        ? AppColors.success.withValues(alpha: 0.3)
                        : const Color(0xFFFCA5A5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _isFullyPaid
                          ? LucideIcons.badgeCheck
                          : LucideIcons.clockAlert,
                      size: 16,
                      color: _isFullyPaid
                          ? AppColors.success
                          : const Color(0xFFDC2626), // RED
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isFullyPaid
                            ? 'Pending (Fully Paid)'
                            : 'PENDING AMOUNT',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _isFullyPaid
                              ? AppColors.success
                              : const Color(0xFFDC2626), // RED
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _isFullyPaid
                          ? '₹0.00'
                          : CurrencyFormatter.format(_pendingAmount),
                      key: const Key('txt_confirm_pending_amount'),
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _isFullyPaid
                            ? AppColors.success
                            : const Color(0xFFDC2626), // RED
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ACTION BUTTONS
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const Key('btn_confirm_purchase_order_commit'),
                      onPressed: (_totalError != null || _paidError != null)
                          ? null
                          : () {
                              if (_invoiceError != null ||
                                  _purchaseDateError != null) {
                                setState(() => _attemptedSubmit = true);
                                return;
                              }
                              Navigator.pop(context, (
                                totalAmount: _enteredTotal,
                                paidAmount: _enteredPaidAmount,
                                invoiceNumber: _enteredInvoiceNumber,
                                purchaseDate: DateTime(
                                  _selectedPurchaseDate!.year,
                                  _selectedPurchaseDate!.month,
                                  _selectedPurchaseDate!.day,
                                ),
                              ));
                            },
                      icon: const Icon(LucideIcons.checkCheck, size: 18),
                      label: Text(
                        'CONFIRM ORDER',
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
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
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Backwards-compatible sheet layout retained for legacy test suites (§5, §13)
class PurchasePaymentConfirmationSheet extends StatefulWidget {
  final SupplierSummary supplier;
  final double totalAmount;
  final int itemCount;

  const PurchasePaymentConfirmationSheet({
    super.key,
    required this.supplier,
    required this.totalAmount,
    required this.itemCount,
  });

  @override
  State<PurchasePaymentConfirmationSheet> createState() =>
      _PurchasePaymentConfirmationSheetState();
}

class _PurchasePaymentConfirmationSheetState
    extends State<PurchasePaymentConfirmationSheet> {
  late final TextEditingController _totalController;
  late final TextEditingController _paidController;
  final _paidFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _totalController = TextEditingController(
      text: widget.totalAmount.toStringAsFixed(2),
    );
    _paidController = TextEditingController(
      text: widget.totalAmount.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _totalController.dispose();
    _paidController.dispose();
    _paidFocusNode.dispose();
    super.dispose();
  }

  double get _enteredTotal =>
      double.tryParse(_totalController.text.trim()) ?? widget.totalAmount;

  double get _enteredPaidAmount =>
      double.tryParse(_paidController.text.trim()) ?? 0.0;

  double get _pendingAmount =>
      math.max(0.0, _enteredTotal - _enteredPaidAmount);

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final isFullyPaid = _enteredPaidAmount >= _enteredTotal;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 20),
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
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
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  LucideIcons.fileCheck2,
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
                      'Confirm Purchase Order',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Supplier: ${widget.supplier.supplier.name} • ${widget.itemCount} items',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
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
          const SizedBox(height: 18),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 16),

          // TOTAL AMOUNT (EDITABLE) (§5)
          Text(
            'TOTAL AMOUNT (Editable)',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: const Key('input_purchase_total_amount'),
            controller: _totalController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: const InputDecoration(
              isDense: true,
              prefixText: '₹ ',
              labelText: 'Enter Total Amount *',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),

          // PAID AMOUNT EDITABLE FIELD (§5, §13)
          Text(
            'PAID AMOUNT (Editable)',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: const Key('input_purchase_paid_amount'),
            controller: _paidController,
            focusNode: _paidFocusNode,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              isDense: true,
              prefixText: '₹ ',
              labelText: 'Enter Paid Amount *',
              hintText: 'e.g. ${_enteredTotal.toStringAsFixed(2)}',
              errorText: _enteredPaidAmount > _enteredTotal
                  ? 'Paid amount cannot exceed total bill amount'
                  : null,
              suffixIcon: IconButton(
                icon: const Icon(LucideIcons.checkCheck, size: 18),
                tooltip: 'Full Payment',
                onPressed: () {
                  _paidController.text = _enteredTotal.toStringAsFixed(2);
                  setState(() {});
                },
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),

          // PENDING AMOUNT DYNAMIC DISPLAY IN RED (§5)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isFullyPaid
                  ? AppColors.successBg
                  : const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: isFullyPaid
                    ? AppColors.success.withValues(alpha: 0.3)
                    : const Color(0xFFFCA5A5),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      isFullyPaid
                          ? LucideIcons.badgeCheck
                          : LucideIcons.clockAlert,
                      size: 16,
                      color: isFullyPaid
                          ? AppColors.success
                          : const Color(0xFFDC2626), // RED
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isFullyPaid
                          ? 'PENDING AMOUNT (Fully Paid)'
                          : 'PENDING AMOUNT',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isFullyPaid
                            ? AppColors.success
                            : const Color(0xFFDC2626), // RED
                      ),
                    ),
                  ],
                ),
                Text(
                  isFullyPaid
                      ? '₹0.00'
                      : CurrencyFormatter.format(_pendingAmount),
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: isFullyPaid
                        ? AppColors.success
                        : const Color(0xFFDC2626), // RED
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ACTION BUTTONS
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  key: const Key('btn_confirm_purchase_order_commit'),
                  onPressed: () {
                    final paid = _enteredPaidAmount;
                    Navigator.pop(context, (
                      totalAmount: _enteredTotal,
                      paidAmount: paid,
                    ));
                  },
                  icon: const Icon(LucideIcons.checkCheck, size: 18),
                  label: Text(
                    'CONFIRM ORDER',
                    style: GoogleFonts.outfit(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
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
            ],
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// PURCHASE SUCCESS ANIMATED DIALOG (§14)
// -------------------------------------------------------------

class _PurchaseSuccessDialog extends StatelessWidget {
  final String supplierName;
  final double totalAmount;
  final double paidAmount;
  final double pendingAmount;
  final String invoiceNumber;
  final DateTime? purchaseDate;
  final int itemCount;
  final VoidCallback onDismiss;

  const _PurchaseSuccessDialog({
    required this.supplierName,
    required this.totalAmount,
    required this.paidAmount,
    required this.pendingAmount,
    required this.invoiceNumber,
    this.purchaseDate,
    required this.itemCount,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      contentPadding: const EdgeInsets.all(22),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: AppColors.successBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              LucideIcons.checkCircle2,
              size: 40,
              color: AppColors.success,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Purchase Order Completed!',
            style: GoogleFonts.outfit(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'Invoice #$invoiceNumber recorded successfully.',
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                _buildInfoRow('Supplier', supplierName),
                if (purchaseDate != null) ...[
                  const SizedBox(height: 6),
                  _buildInfoRow(
                    'Purchase Date',
                    DateFormat('dd MMM yyyy').format(purchaseDate!),
                  ),
                ],
                const SizedBox(height: 6),
                _buildInfoRow('Items', '$itemCount products'),
                const SizedBox(height: 6),
                _buildInfoRow(
                  'Total Amount',
                  CurrencyFormatter.format(totalAmount),
                ),
                const SizedBox(height: 6),
                _buildInfoRow(
                  'Paid Amount',
                  CurrencyFormatter.format(paidAmount),
                ),
                if (pendingAmount > 0) ...[
                  const SizedBox(height: 6),
                  _buildInfoRow(
                    'Pending Balance',
                    CurrencyFormatter.format(pendingAmount),
                    valueColor: AppColors.warning,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const Key('btn_purchase_success_dismiss'),
              onPressed: onDismiss,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: Text(
                'DONE',
                style: GoogleFonts.outfit(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {Color? valueColor}) {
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
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------
// STANDALONE SUPPLIER PICKER MODAL SHEET (FALLBACK)
// -------------------------------------------------------------

class _SupplierPickerModalSheet extends ConsumerStatefulWidget {
  final void Function(SupplierSummary supplier) onSelect;

  const _SupplierPickerModalSheet({required this.onSelect});

  @override
  ConsumerState<_SupplierPickerModalSheet> createState() =>
      _SupplierPickerModalSheetState();
}

class _SupplierPickerModalSheetState
    extends ConsumerState<_SupplierPickerModalSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final suppliersAsync = ref.watch(supplierSummariesStreamProvider);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Select Supplier',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Search supplier by name or phone...',
              prefixIcon: Icon(LucideIcons.search, size: 16),
            ),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: suppliersAsync.when(
              data: (list) {
                final filtered = list.where((s) {
                  if (_query.isEmpty) return true;
                  final name = s.supplier.name.toLowerCase();
                  final phone = s.supplier.phone.toLowerCase();
                  return name.contains(_query) || phone.contains(_query);
                }).toList();

                if (filtered.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('No suppliers found.')),
                  );
                }

                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final item = filtered[i];
                    return ListTile(
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.truck,
                          size: 16,
                          color: AppColors.primaryDark,
                        ),
                      ),
                      title: Text(
                        item.supplier.name,
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        item.supplier.phone,
                        style: GoogleFonts.inter(fontSize: 12),
                      ),
                      onTap: () => widget.onSelect(item),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),
        ],
      ),
    );
  }
}
