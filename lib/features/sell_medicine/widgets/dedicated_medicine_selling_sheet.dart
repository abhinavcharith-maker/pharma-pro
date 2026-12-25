import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/indian_date_formatter.dart';
import '../../../core/widgets/reusable_widgets.dart';

/// Dedicated full-width / full-page medicine selling section (§10, §11, §12)
/// Enforces:
/// - Displaying Medicine details, stock, pricing, and placement
/// - FEFO-ordered available batches display
/// - Mandatory batch selection before selling
/// - Dual Sheets + Units quantity controls (§9)
/// - Deduction strictly from selected batch
class DedicatedMedicineSellingSheet extends ConsumerStatefulWidget {
  final MedicineWithStock item;
  final String? matchedBatchNumber;
  final void Function(
    MedicineWithStock item,
    double quantity,
    int sheets,
    int units,
    String sellingMode,
    MedicineBatch batch,
  ) onSell;

  const DedicatedMedicineSellingSheet({
    super.key,
    required this.item,
    this.matchedBatchNumber,
    required this.onSell,
  });

  @override
  ConsumerState<DedicatedMedicineSellingSheet> createState() =>
      _DedicatedMedicineSellingSheetState();
}

class _DedicatedMedicineSellingSheetState
    extends ConsumerState<DedicatedMedicineSellingSheet> {
  final _sheetsController = TextEditingController(text: '0');
  final _unitsController = TextEditingController(text: '0');
  final _sheetsFocusNode = FocusNode();
  final _unitsFocusNode = FocusNode();
  final _singleUnitsFocusNode = FocusNode();

  List<MedicineBatch> _batches = [];
  bool _isLoading = true;
  int? _selectedBatchId;

  @override
  void initState() {
    super.initState();
    _sheetsController.text = '0';
    _unitsController.text = '0';

    _sheetsFocusNode.addListener(() {
      if (_sheetsFocusNode.hasFocus) {
        if (_sheetsController.text.trim() == '0') {
          _sheetsController.clear();
        } else {
          _selectAll(_sheetsController);
        }
      } else {
        if (_sheetsController.text.trim().isEmpty) {
          _sheetsController.text = '0';
        }
      }
    });

    _unitsFocusNode.addListener(() {
      if (_unitsFocusNode.hasFocus) {
        if (_unitsController.text.trim() == '0') {
          _unitsController.clear();
        } else {
          _selectAll(_unitsController);
        }
      } else {
        if (_unitsController.text.trim().isEmpty) {
          _unitsController.text = '0';
        }
      }
    });

    _singleUnitsFocusNode.addListener(() {
      if (_singleUnitsFocusNode.hasFocus) {
        if (_unitsController.text.trim() == '0') {
          _unitsController.clear();
        } else {
          _selectAll(_unitsController);
        }
      } else {
        if (_unitsController.text.trim().isEmpty) {
          _unitsController.text = '0';
        }
      }
    });

    _loadBatches();
  }

  void _selectAll(TextEditingController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
    });
  }

  void _handleQuantityChanged(TextEditingController controller, String val) {
    if (val.length > 1 && val.startsWith('0')) {
      final stripped = val.replaceFirst(RegExp(r'^0+'), '');
      final newText = stripped.isEmpty ? '0' : stripped;
      controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    _sheetsFocusNode.dispose();
    _unitsFocusNode.dispose();
    _singleUnitsFocusNode.dispose();
    _sheetsController.dispose();
    _unitsController.dispose();
    super.dispose();
  }

  Future<void> _loadBatches() async {
    final db = ref.read(databaseProvider);
    final rawBatches =
        await db.getAvailableBatchesForMedicine(widget.item.medicine.id);

    if (mounted) {
      setState(() {
        _isLoading = false;

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        // FEFO: Sort unexpired batches with available stock (> 0) by earliest expiry first
        final unexpiredWithStock = rawBatches
            .where((b) => b.quantity > 0 && !b.expiryDate.isBefore(today))
            .toList()
          ..sort((a, b) {
            final cmp = a.expiryDate.compareTo(b.expiryDate);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });

        // Other batches (expired with stock, or batches with zero stock)
        final expiredWithStock = rawBatches
            .where((b) => b.quantity > 0 && b.expiryDate.isBefore(today))
            .toList()
          ..sort((a, b) {
            final cmp = a.expiryDate.compareTo(b.expiryDate);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });

        final zeroStockBatches = rawBatches
            .where((b) => b.quantity <= 0)
            .toList()
          ..sort((a, b) {
            final cmp = a.expiryDate.compareTo(b.expiryDate);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });

        _batches = [
          ...unexpiredWithStock,
          ...expiredWithStock,
          ...zeroStockBatches,
        ];

        if (unexpiredWithStock.isNotEmpty) {
          _selectedBatchId = unexpiredWithStock.first.id;
        } else if (expiredWithStock.isNotEmpty) {
          _selectedBatchId = expiredWithStock.first.id;
        } else if (_batches.isNotEmpty) {
          _selectedBatchId = _batches.first.id;
        } else {
          _selectedBatchId = null;
        }
      });
    }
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

  MedicineBatch? get _selectedBatch {
    if (_selectedBatchId == null) return null;
    try {
      return _batches.firstWhere((b) => b.id == _selectedBatchId);
    } catch (_) {
      return null;
    }
  }

  void _handleConfirmSell() {
    final selected = _selectedBatch;
    if (selected == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a batch to sell from.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final totalUnits = _calculatedEquivalentUnits;
    if (totalUnits <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid quantity greater than zero.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final cart = ref.read(cartProvider);
    final alreadyInCartForBatch = cart.items
        .where((i) => i.explicitBatchId == selected.id)
        .fold<double>(0.0, (sum, i) {
          final ups = i.medicine.unitsPerSheet > 1
              ? i.medicine.unitsPerSheet
              : 1;
          final baseQty = i.sellingMode == 'sheets'
              ? i.quantity * ups
              : i.quantity;
          return sum + baseQty;
        });
    final remainingInBatch = math.max(
      0.0,
      selected.quantity - alreadyInCartForBatch,
    );

    if (totalUnits > remainingInBatch + 0.0001) {
      final msg = alreadyInCartForBatch > 0
          ? 'Batch "${selected.batchNumber}" only has ${remainingInBatch.toInt()} units remaining (${alreadyInCartForBatch.toInt()} already in cart).'
          : 'Batch "${selected.batchNumber}" only has ${selected.quantity.toInt()} units available.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final sheets = int.tryParse(_sheetsController.text.trim()) ?? 0;
    final units = int.tryParse(_unitsController.text.trim()) ?? 0;

    HapticFeedback.heavyImpact();
    Navigator.pop(context);
    widget.onSell(
      widget.item,
      totalUnits.toDouble(),
      sheets,
      units,
      'units',
      selected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.item.medicine;
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final ups = med.unitsPerSheet > 1 ? med.unitsPerSheet : 1;
    final unitPrice = widget.item.unitSellingPrice;
    final sheetPrice = unitPrice * ups;

    final totalUnits = _calculatedEquivalentUnits;
    final selectedBatch = _selectedBatch;
    final double maxBatchQuantity = selectedBatch?.quantity ?? 0.0;
    final bool isExceedingBatch =
        selectedBatch != null && totalUnits > maxBatchQuantity;
    final double totalPrice = totalUnits * unitPrice;
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;

    return PopScope(
      canPop: true,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        padding: EdgeInsets.only(
          top: 16,
          left: 18,
          right: 18,
          bottom: math.max(navBottom, 16.0),
        ),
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
            // Handle Bar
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

            // Top Header: Medicine Details & Close button
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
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
                              style: GoogleFonts.outfit(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (med.placement.trim().isNotEmpty) ...[
                  const SizedBox(width: 8),
                  PlacementChip(
                    placement: med.placement,
                    medicineName: med.name,
                  ),
                ],
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 20),
                  onPressed: () => Navigator.pop(context),
                  color: AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Stock & Price Banner (Requirement 12: responsive multi-row layout preventing overflow)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.boxes,
                        size: 16,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Total Stock: ${widget.item.totalStock.toInt()} units',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: widget.item.totalStock <= 0
                                ? AppColors.outOfStock
                                : (widget.item.totalStock <= med.minStockThreshold
                                    ? AppColors.lowStock
                                    : const Color(0xFF10B981)),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isSheetsSupported)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Price Per Sheet: ',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            Text(
                              '₹${sheetPrice.toStringAsFixed(2)}',
                              style: GoogleFonts.outfit(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isSheetsSupported
                                ? 'Price Per Unit: '
                                : 'Selling Price: ',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            '₹${unitPrice.toStringAsFixed(2)}',
                            style: GoogleFonts.outfit(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (isSheetsSupported)
                            Text(
                              ' / unit',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Scrollable Content: Batches + Quantity Controls
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ---------------------------------------------------------
                    // 1. BATCH SELECTION (MANDATORY & FEFO-ORDERED §11)
                    // ---------------------------------------------------------
                    Text(
                      'Select Batch to Sell From *',
                      style: GoogleFonts.outfit(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),

                    if (_isLoading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else if (_batches.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.warningBg,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              LucideIcons.alertTriangle,
                              color: AppColors.warning,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'No available unexpired batches found for this medicine. Please add stock with strict batch details in Stock Management.',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _batches.length,
                        separatorBuilder: (ctx, i) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final batch = _batches[index];
                          final isSelected = _selectedBatchId == batch.id;
                          final isMatched = widget.matchedBatchNumber != null &&
                              batch.batchNumber.toLowerCase() ==
                                  widget.matchedBatchNumber!.toLowerCase();
                          final now = DateTime.now();
                          final today = DateTime(now.year, now.month, now.day);
                          final isExpired = batch.expiryDate.isBefore(today);
                          final isZeroStock = batch.quantity <= 0;
                          final daysToExpiry =
                              batch.expiryDate.difference(now).inDays;
                          final isNearExpiry = !isExpired && daysToExpiry <= 90;

                          final unexpiredWithStock = _batches.where(
                            (b) => b.quantity > 0 && !b.expiryDate.isBefore(today),
                          );
                          final isEarliestExpiry = unexpiredWithStock.isNotEmpty &&
                              batch.id == unexpiredWithStock.first.id;

                          return InkWell(
                            key: ValueKey('batch_sell_tile_${batch.id}'),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _selectedBatchId = batch.id;
                              });
                            },
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.primarySoft
                                    : AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.md),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.primary
                                      : (isMatched
                                          ? AppColors.cyanVibrant
                                          : AppColors.border),
                                  width: isSelected ? 2.0 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    isSelected
                                        ? LucideIcons.checkCircle2
                                        : LucideIcons.circle,
                                    size: 20,
                                    color: isSelected
                                        ? AppColors.primary
                                        : AppColors.textSecondary,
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
                                              'Batch: ${batch.batchNumber}',
                                              style: GoogleFonts.outfit(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            if (isMatched) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.cyanSoft,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'Search Match',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.primaryDark,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (isEarliestExpiry) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.primarySoft,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'Earliest Expiry',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.primaryDark,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (isExpired) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.errorBg,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'Expired',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.error,
                                                  ),
                                                ),
                                              ),
                                            ] else if (isZeroStock) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 1.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'Out of Stock',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.textSecondary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          children: [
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
                                            if (batch.purchasePrice > 0) ...[
                                              const SizedBox(width: 8),
                                              Text(
                                                '• Cost: ₹${batch.purchasePrice.toStringAsFixed(2)}',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11.5,
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: (batch.quantity > 0 && !isExpired)
                                              ? const Color(0xFFDCFCE7)
                                              : (isZeroStock
                                                  ? AppColors.outOfStockBg
                                                  : AppColors.surfaceElevated),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: (batch.quantity > 0 && !isExpired)
                                                ? const Color(0xFF86EFAC)
                                                : (isZeroStock
                                                    ? AppColors.outOfStock.withValues(alpha: 0.3)
                                                    : AppColors.border),
                                            width: 0.8,
                                          ),
                                        ),
                                        child: Text(
                                          '${batch.quantity.toInt()} units',
                                          style: GoogleFonts.outfit(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: (batch.quantity > 0 && !isExpired)
                                                ? const Color(0xFF15803D)
                                                : (isZeroStock
                                                    ? AppColors.outOfStock
                                                    : AppColors.textPrimary),
                                          ),
                                        ),
                                      ),
                                      if (isSheetsSupported)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2, right: 2),
                                          child: Text(
                                            '${(batch.quantity / ups).toStringAsFixed(1)} sheets',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    const SizedBox(height: 20),

                    // ---------------------------------------------------------
                    // 2. QUANTITY CONTROLS (SHEETS + UNITS §4C, §4D)
                    // ---------------------------------------------------------
                    Text(
                      'Quantity to Sell',
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),

                    if (isSheetsSupported) ...[
                      // 1. Sheets Control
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
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        LucideIcons.layers,
                                        size: 16,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Sheets',
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    '1 Sheet = $ups Units',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: const Key('btn_decrement_sheets'),
                                  icon: const Icon(LucideIcons.minus, size: 16),
                                  onPressed: (int.tryParse(_sheetsController.text.trim()) ?? 0) > 0
                                      ? () {
                                          HapticFeedback.selectionClick();
                                          final cur = int.tryParse(_sheetsController.text.trim()) ?? 0;
                                          setState(() {
                                            _sheetsController.text = (cur - 1).toString();
                                          });
                                        }
                                      : null,
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 72,
                                  height: 38,
                                  child: TextFormField(
                                    key: const Key('input_sell_batch_sheets'),
                                    controller: _sheetsController,
                                    focusNode: _sheetsFocusNode,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    textAlign: TextAlign.center,
                                    showCursor: true,
                                    cursorColor: AppColors.primary,
                                    cursorWidth: 2.0,
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                      hintText: '0',
                                      hintStyle: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    onTap: () {
                                      if (_sheetsController.text.trim() == '0') {
                                        _sheetsController.clear();
                                      } else {
                                        _selectAll(_sheetsController);
                                      }
                                    },
                                    onChanged: (val) => _handleQuantityChanged(_sheetsController, val),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  key: const Key('btn_increment_sheets'),
                                  icon: const Icon(LucideIcons.plus, size: 16),
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    final cur = int.tryParse(_sheetsController.text.trim()) ?? 0;
                                    setState(() {
                                      _sheetsController.text = (cur + 1).toString();
                                    });
                                  },
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // 2. Single Units Control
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
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        LucideIcons.pill,
                                        size: 16,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Single Units',
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    'Individual units to sell',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: const Key('btn_decrement_units'),
                                  icon: const Icon(LucideIcons.minus, size: 16),
                                  onPressed: (int.tryParse(_unitsController.text.trim()) ?? 0) > 0
                                      ? () {
                                          HapticFeedback.selectionClick();
                                          final cur = int.tryParse(_unitsController.text.trim()) ?? 0;
                                          setState(() {
                                            _unitsController.text = (cur - 1).toString();
                                          });
                                        }
                                      : null,
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 72,
                                  height: 38,
                                  child: TextFormField(
                                    key: const Key('input_sell_batch_units'),
                                    controller: _unitsController,
                                    focusNode: _unitsFocusNode,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    textAlign: TextAlign.center,
                                    showCursor: true,
                                    cursorColor: AppColors.primary,
                                    cursorWidth: 2.0,
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                      hintText: '0',
                                      hintStyle: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    onTap: () {
                                      if (_unitsController.text.trim() == '0') {
                                        _unitsController.clear();
                                      } else {
                                        _selectAll(_unitsController);
                                      }
                                    },
                                    onChanged: (val) => _handleQuantityChanged(_unitsController, val),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  key: const Key('btn_increment_units'),
                                  icon: const Icon(LucideIcons.plus, size: 16),
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    final cur = int.tryParse(_unitsController.text.trim()) ?? 0;
                                    setState(() {
                                      _unitsController.text = (cur + 1).toString();
                                    });
                                  },
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      // Units only for items sold as units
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
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        LucideIcons.pill,
                                        size: 16,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Units to Sell',
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    'Individual units',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: const Key('btn_decrement_single_units'),
                                  icon: const Icon(LucideIcons.minus, size: 16),
                                  onPressed: (int.tryParse(_unitsController.text.trim()) ?? 0) > 0
                                      ? () {
                                          HapticFeedback.selectionClick();
                                          final cur = int.tryParse(_unitsController.text.trim()) ?? 0;
                                          setState(() {
                                            _unitsController.text = (cur - 1).toString();
                                          });
                                        }
                                      : null,
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 72,
                                  height: 38,
                                  child: TextFormField(
                                    key: const Key('input_sell_batch_single_units'),
                                    controller: _unitsController,
                                    focusNode: _singleUnitsFocusNode,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    textAlign: TextAlign.center,
                                    showCursor: true,
                                    cursorColor: AppColors.primary,
                                    cursorWidth: 2.0,
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                      hintText: '0',
                                      hintStyle: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    onTap: () {
                                      if (_unitsController.text.trim() == '0') {
                                        _unitsController.clear();
                                      } else {
                                        _selectAll(_unitsController);
                                      }
                                    },
                                    onChanged: (val) => _handleQuantityChanged(_unitsController, val),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  key: const Key('btn_increment_single_units'),
                                  icon: const Icon(LucideIcons.plus, size: 16),
                                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    final cur = int.tryParse(_unitsController.text.trim()) ?? 0;
                                    setState(() {
                                      _unitsController.text = (cur + 1).toString();
                                    });
                                  },
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(AppRadii.sm),
                                      side: const BorderSide(color: AppColors.border),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),

                    // Warning banner if exceeding selected batch stock
                    if (isExceedingBatch) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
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
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Selected batch only has ${maxBatchQuantity.toInt()} units available in stock.',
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
                      const SizedBox(height: 8),
                    ],

                    // Equivalent breakdown container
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
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              isSheetsSupported
                                  ? 'Selling: ${int.tryParse(_sheetsController.text.trim()) ?? 0} Sheets + ${int.tryParse(_unitsController.text.trim()) ?? 0} Units'
                                  : 'Selling: $totalUnits Units',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          Text(
                            '$totalUnits Total Units',
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

            // -------------------------------------------------------------
            // 3. BOTTOM SUMMARY & ADD TO CART BUTTON (§4E)
            // -------------------------------------------------------------
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Total Price',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            '₹${totalPrice.toStringAsFixed(2)}',
                            style: GoogleFonts.outfit(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        selectedBatch != null
                            ? 'Batch #${selectedBatch.batchNumber}'
                            : 'Select a Batch *',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selectedBatch != null
                              ? AppColors.primaryDark
                              : AppColors.error,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key('btn_confirm_add_batch_to_cart'),
                      onPressed: (_batches.isEmpty ||
                              selectedBatch == null ||
                              totalUnits <= 0 ||
                              isExceedingBatch)
                          ? null
                          : _handleConfirmSell,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                        disabledBackgroundColor:
                            AppColors.primary.withValues(alpha: 0.3),
                      ),
                      child: Text(
                        'ADD TO CART',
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
          ],
        ),
      ),
    );
  }
}
