import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/indian_date_formatter.dart';
import '../../../core/widgets/reusable_widgets.dart';

import '../../stock_management/widgets/batch_assignment_sheet.dart';

enum PurchaseQtyMode { sheets, units }

/// Temporary staged item in the Purchase Cart (Requirements 6, 7, 9, 10, 11)
class PurchaseCartItem {
  final Medicine? medicine;
  final MedicineWithStock? medicineWithStock;
  final String batchNumber;
  final DateTime? expiryDate;
  final int reminderMonths;
  final int sheets;
  final int units;
  final double totalUnits;
  final double unitRate;
  final double sheetRate;
  final double lineTotal;
  final String? hsnCode;
  final double? gstPercentage;

  // Legacy/compatibility fields
  final int? medicineId;
  final String medicineName;
  final String? strength;
  final String? company;
  final String? placement;
  final String soldAs;
  final int unitsPerSheet;
  final double sellingPrice;
  final double? minStockThreshold;
  final PurchaseQtyMode qtyMode;
  final double inputQty;
  final double inputRate;
  final double baseUnitsQty;
  final double baseUnitRate;
  final List<StagedBatch> stagedBatches;

  PurchaseCartItem({
    this.medicine,
    this.medicineWithStock,
    String? batchNumber,
    this.expiryDate,
    this.reminderMonths = 3,
    this.sheets = 0,
    this.units = 0,
    double? totalUnits,
    double? unitRate,
    double? sheetRate,
    double? lineTotal,
    this.hsnCode,
    this.gstPercentage,
    // Legacy named parameters
    int? medicineId,
    String? medicineName,
    this.strength,
    this.company,
    this.placement,
    String? soldAs,
    int? unitsPerSheet,
    double? sellingPrice,
    this.minStockThreshold,
    this.qtyMode = PurchaseQtyMode.units,
    this.inputQty = 0.0,
    this.inputRate = 0.0,
    double? baseUnitsQty,
    double? baseUnitRate,
    List<StagedBatch>? stagedBatches,
  })  : medicineId = medicineId ?? medicine?.id,
        medicineName = medicineName ?? medicine?.name ?? '',
        soldAs = soldAs ?? medicine?.soldAs ?? 'units',
        unitsPerSheet = unitsPerSheet ?? medicine?.unitsPerSheet ?? 1,
        sellingPrice = sellingPrice ?? medicine?.sellingPrice ?? 0.0,
        batchNumber = batchNumber ??
            (stagedBatches != null && stagedBatches.isNotEmpty
                ? stagedBatches.first.batchNumber
                : ''),
        totalUnits = totalUnits ??
            baseUnitsQty ??
            (sheets * (unitsPerSheet ?? medicine?.unitsPerSheet ?? 1) + units)
                .toDouble(),
        unitRate = unitRate ?? baseUnitRate ?? inputRate,
        sheetRate = sheetRate ??
            ((unitRate ?? baseUnitRate ?? inputRate) *
                (unitsPerSheet ?? medicine?.unitsPerSheet ?? 1)),
        lineTotal = lineTotal ??
            ((totalUnits ?? baseUnitsQty ?? (sheets * (unitsPerSheet ?? medicine?.unitsPerSheet ?? 1) + units).toDouble()) *
                (unitRate ?? baseUnitRate ?? inputRate)),
        baseUnitsQty = baseUnitsQty ??
            totalUnits ??
            (sheets * (unitsPerSheet ?? medicine?.unitsPerSheet ?? 1) + units)
                .toDouble(),
        baseUnitRate = baseUnitRate ?? unitRate ?? inputRate,
        stagedBatches = stagedBatches ?? [];

  String get formattedQuantityDisplay {
    final isSheetsSupported = soldAs != 'units' && unitsPerSheet > 1;
    if (isSheetsSupported) {
      if (sheets > 0 && units > 0) {
        return '$sheets sheets + $units units (${totalUnits.toInt()} total units)';
      } else if (sheets > 0) {
        return '$sheets sheets (${totalUnits.toInt()} units)';
      } else {
        return '$units units';
      }
    } else {
      return '${totalUnits.toInt()} units';
    }
  }

  String get formattedRateDisplay {
    final isSheetsSupported = soldAs != 'units' && unitsPerSheet > 1;
    if (isSheetsSupported && sheetRate > 0) {
      return '₹${unitRate.toStringAsFixed(2)} / unit (₹${sheetRate.toStringAsFixed(2)} / sheet)';
    }
    return '₹${unitRate.toStringAsFixed(2)} / unit';
  }
}

/// Dedicated Purchasing Bottom Sheet — UI/UX counterpart of DedicatedMedicineSellingSheet
/// Enforces:
/// - Medicine details & stock display
/// - Mandatory Batch Number & Expiry Date (initially empty)
/// - Expiry Reminder Period (default 3 months)
/// - Dual Sheets + Units quantity entry
/// - Dual Per Sheet <-> Per Unit purchasing rate entry
class DedicatedMedicinePurchasingSheet extends ConsumerStatefulWidget {
  final MedicineWithStock item;
  final SupplierSummary? supplier;
  final void Function(PurchaseCartItem cartItem) onAddToCart;

  final bool isDialog;

  const DedicatedMedicinePurchasingSheet({
    super.key,
    required this.item,
    this.supplier,
    required this.onAddToCart,
    this.isDialog = true,
  });

  @override
  ConsumerState<DedicatedMedicinePurchasingSheet> createState() =>
      _DedicatedMedicinePurchasingSheetState();
}

class _DedicatedMedicinePurchasingSheetState
    extends ConsumerState<DedicatedMedicinePurchasingSheet> {
  final _sheetsController = TextEditingController(text: '0');
  final _unitsController = TextEditingController(text: '0');
  final _batchNumberController = TextEditingController();
  final _expiryController = TextEditingController();
  final _unitRateController = TextEditingController();
  final _sheetRateController = TextEditingController();

  final _sheetsFocusNode = FocusNode();
  final _unitsFocusNode = FocusNode();
  final _batchNumberFocusNode = FocusNode();
  final _unitRateFocusNode = FocusNode();
  final _sheetRateFocusNode = FocusNode();

  DateTime? _expiryDate;
  int _reminderMonths = 3; // Default 3 months (§7)

  bool _isSyncingRates = false;
  String? _batchError;
  String? _expiryError;
  String? _quantityError;
  String? _rateError;

  @override
  void initState() {
    super.initState();
    _reminderMonths = 3;

    // Quantity Focus listeners for smooth 0 clearing and full select
    _setupQuantityFocusListener(_sheetsFocusNode, _sheetsController);
    _setupQuantityFocusListener(_unitsFocusNode, _unitsController);
  }

  void _setupQuantityFocusListener(
    FocusNode focusNode,
    TextEditingController controller,
  ) {
    focusNode.addListener(() {
      if (focusNode.hasFocus) {
        if (controller.text.trim() == '0') {
          controller.clear();
        } else {
          controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: controller.text.length,
          );
        }
      } else {
        if (controller.text.trim().isEmpty) {
          controller.text = '0';
        }
      }
    });
  }

  @override
  void dispose() {
    _sheetsController.dispose();
    _unitsController.dispose();
    _batchNumberController.dispose();
    _expiryController.dispose();
    _unitRateController.dispose();
    _sheetRateController.dispose();

    _sheetsFocusNode.dispose();
    _unitsFocusNode.dispose();
    _batchNumberFocusNode.dispose();
    _unitRateFocusNode.dispose();
    _sheetRateFocusNode.dispose();
    super.dispose();
  }

  bool get _isSheetsSupported {
    final med = widget.item.medicine;
    return med.soldAs != 'units' && med.unitsPerSheet > 1;
  }

  int get _ups {
    final med = widget.item.medicine;
    return _isSheetsSupported ? med.unitsPerSheet : 1;
  }

  int get _enteredSheets => int.tryParse(_sheetsController.text.trim()) ?? 0;
  int get _enteredUnits => int.tryParse(_unitsController.text.trim()) ?? 0;

  double get _calculatedTotalUnits {
    if (_isSheetsSupported) {
      return (_enteredSheets * _ups + _enteredUnits).toDouble();
    }
    return _enteredUnits.toDouble();
  }

  double get _enteredUnitRate =>
      double.tryParse(_unitRateController.text.trim()) ?? 0.0;

  double get _enteredSheetRate =>
      double.tryParse(_sheetRateController.text.trim()) ?? 0.0;

  double get _calculatedLineTotal {
    return _calculatedTotalUnits * _enteredUnitRate;
  }

  void _onSheetRateChanged(String v) {
    if (_isSyncingRates) return;
    final sheetVal = double.tryParse(v.trim());
    _isSyncingRates = true;
    if (sheetVal != null && sheetVal >= 0) {
      final unitVal = sheetVal / _ups;
      _unitRateController.text = (unitVal % 1 == 0)
          ? unitVal.toInt().toString()
          : unitVal.toStringAsFixed(2);
    } else if (v.trim().isEmpty) {
      _unitRateController.text = '';
    }
    _isSyncingRates = false;
    if (_rateError != null) setState(() => _rateError = null);
    setState(() {});
  }

  void _onUnitRateChanged(String v) {
    if (_isSyncingRates) return;
    final unitVal = double.tryParse(v.trim());
    _isSyncingRates = true;
    if (unitVal != null && unitVal >= 0) {
      final sheetVal = unitVal * _ups;
      _sheetRateController.text = (sheetVal % 1 == 0)
          ? sheetVal.toInt().toString()
          : sheetVal.toStringAsFixed(2);
    } else if (v.trim().isEmpty) {
      _sheetRateController.text = '';
    }
    _isSyncingRates = false;
    if (_rateError != null) setState(() => _rateError = null);
    setState(() {});
  }

  void _incrementSheets() {
    HapticFeedback.selectionClick();
    final cur = _enteredSheets;
    _sheetsController.text = (cur + 1).toString();
    if (_quantityError != null) setState(() => _quantityError = null);
    setState(() {});
  }

  void _decrementSheets() {
    HapticFeedback.selectionClick();
    final cur = _enteredSheets;
    if (cur > 0) {
      _sheetsController.text = (cur - 1).toString();
      setState(() {});
    }
  }

  void _incrementUnits() {
    HapticFeedback.selectionClick();
    final cur = _enteredUnits;
    _unitsController.text = (cur + 1).toString();
    if (_quantityError != null) setState(() => _quantityError = null);
    setState(() {});
  }

  void _decrementUnits() {
    HapticFeedback.selectionClick();
    final cur = _enteredUnits;
    if (cur > 0) {
      _unitsController.text = (cur - 1).toString();
      setState(() {});
    }
  }

  void _handleAddToCart() {
    final batchNum = _batchNumberController.text.trim();
    final totalUnits = _calculatedTotalUnits;
    final unitRate = _enteredUnitRate;
    final sheetRate = _isSheetsSupported
        ? _enteredSheetRate
        : (unitRate * _ups);

    if (_expiryDate == null && _expiryController.text.trim().isNotEmpty) {
      _expiryDate = IndianDateFormatter.parseMonthYear(_expiryController.text.trim());
    }

    setState(() {
      _batchError = batchNum.isEmpty
          ? 'Batch Number is mandatory for purchases in PharmaPro Plus.'
          : null;
      _expiryError = _expiryDate == null
          ? 'Expiry Date is mandatory (MM/YYYY).'
          : (_expiryDate!.isBefore(DateTime.now())
              ? 'Expiry date needs to be valid.'
              : null);
      _quantityError = totalUnits <= 0
          ? 'Please enter a valid purchase quantity (sheets and/or units).'
          : null;
      _rateError = unitRate <= 0
          ? 'Purchasing Rate is mandatory and must be greater than ₹0.'
          : null;
    });

    if (_batchError != null ||
        _expiryError != null ||
        _quantityError != null ||
        _rateError != null) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _batchError ??
                _expiryError ??
                _quantityError ??
                _rateError!,
          ),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final cartItem = PurchaseCartItem(
      medicine: widget.item.medicine,
      medicineWithStock: widget.item,
      batchNumber: batchNum,
      expiryDate: _expiryDate!,
      reminderMonths: _reminderMonths,
      sheets: _enteredSheets,
      units: _enteredUnits,
      totalUnits: totalUnits,
      unitRate: unitRate,
      sheetRate: sheetRate,
      lineTotal: totalUnits * unitRate,
    );

    widget.onAddToCart(cartItem);
    HapticFeedback.mediumImpact();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final med = widget.item.medicine;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: widget.isDialog
            ? BorderRadius.circular(AppRadii.xl)
            : const BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // -------------------------------------------------------------
          // DRAG HANDLE & CLOSE BUTTON HEADER
          // -------------------------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          LucideIcons.shoppingBag,
                          size: 16,
                          color: AppColors.primaryDark,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Purchase Medicine',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 20),
                  color: AppColors.textSecondary,
                  onPressed: () => Navigator.pop(context),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: 'Close',
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),

          // -------------------------------------------------------------
          // SCROLLABLE FORM BODY
          // -------------------------------------------------------------
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. MEDICINE IDENTITY & STOCK HERO CARD
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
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
                                    style: GoogleFonts.outfit(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PlacementChip(
                              placement: med.placement,
                              medicineName: med.name,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1, color: AppColors.border),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Current Stock: ${widget.item.totalStock.toInt()} units',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                            ),
                            if (_isSheetsSupported)
                              Text(
                                'Units / Sheet: $_ups',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.textSecondary,
                                ),
                              )
                            else
                              Text(
                                'Single Unit Item',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                        if (widget.supplier != null) ...[
                          const SizedBox(height: 8),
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
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  LucideIcons.truck,
                                  size: 13,
                                  color: AppColors.primaryDark,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Purchasing from: ${widget.supplier!.supplier.name}',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primaryDark,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 2. MANDATORY BATCH INFORMATION (§7)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: (_batchError != null || _expiryError != null)
                            ? AppColors.error
                            : AppColors.border,
                      ),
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
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Quick-fill existing batches if available
                        if (widget.item.batches.isNotEmpty) ...[
                          Text(
                            'Select from Existing Batches or Enter New:',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: widget.item.batches.map((b) {
                              final isSelected =
                                  _batchNumberController.text.trim().toUpperCase() ==
                                      b.batchNumber.trim().toUpperCase();
                              return ActionChip(
                                label: Text(
                                  '${b.batchNumber} (Exp: ${IndianDateFormatter.format(b.expiryDate)})',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                  ),
                                ),
                                backgroundColor: isSelected
                                    ? AppColors.primary
                                    : AppColors.surface,
                                side: BorderSide(
                                  color: isSelected
                                      ? AppColors.primary
                                      : AppColors.border,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _batchNumberController.text = b.batchNumber;
                                    _batchError = null;
                                    _expiryDate = b.expiryDate;
                                    _expiryError = null;
                                    if (b.reminderDays > 0) {
                                      _reminderMonths = math.max(
                                        1,
                                        (b.reminderDays / 30).round(),
                                      );
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Batch Number Field
                        TextFormField(
                          key: const Key('input_purchase_batch_number'),
                          controller: _batchNumberController,
                          focusNode: _batchNumberFocusNode,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: 'Batch Number *',
                            hintText: 'e.g. BTH-88210',
                            prefixIcon: const Icon(LucideIcons.barcode, size: 16),
                            errorText: _batchError,
                          ),
                          onChanged: (_) {
                            if (_batchError != null) {
                              setState(() => _batchError = null);
                            }
                            setState(() {});
                          },
                        ),
                        const SizedBox(height: 12),

                        // Expiry Date (MM/YYYY) (Mandatory, Initially Empty §7, §14)
                        ExpiryMonthYearInputField(
                          key: const Key('input_purchase_expiry_date'),
                          pickerKey: const Key('picker_purchase_expiry_date'),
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
                        const SizedBox(height: 12),

                        // Expiry Reminder Duration (Mandatory §7, default 3 months)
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
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 3. PURCHASE QUANTITY ENTRY (§9)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: _quantityError != null
                            ? AppColors.error
                            : AppColors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.packagePlus,
                              size: 16,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Purchase Quantity',
                                style: GoogleFonts.outfit(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (_isSheetsSupported) ...[
                          Row(
                            children: [
                              // Sheets Column
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Sheets ($_ups/sheet)',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    _buildQuantitySpinner(
                                      controller: _sheetsController,
                                      focusNode: _sheetsFocusNode,
                                      onIncrement: _incrementSheets,
                                      onDecrement: _decrementSheets,
                                      keyPrefix: 'purchase_sheets',
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Single Units Column
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Single Units',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    _buildQuantitySpinner(
                                      controller: _unitsController,
                                      focusNode: _unitsFocusNode,
                                      onIncrement: _incrementUnits,
                                      onDecrement: _decrementUnits,
                                      keyPrefix: 'purchase_units',
                                    ),
                                  ],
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
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                            ),
                            child: Text(
                              'Total: $_enteredSheets sheets + $_enteredUnits units = ${_calculatedTotalUnits.toInt()} units',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                        ] else ...[
                          Text(
                            'Units Quantity',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          _buildQuantitySpinner(
                            controller: _unitsController,
                            focusNode: _unitsFocusNode,
                            onIncrement: _incrementUnits,
                            onDecrement: _decrementUnits,
                            keyPrefix: 'purchase_single_units',
                          ),
                        ],

                        if (_quantityError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, left: 4),
                            child: Text(
                              _quantityError!,
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppColors.error,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 4. PURCHASING RATE ENTRY (§10)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: _rateError != null
                            ? AppColors.error
                            : AppColors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.indianRupee,
                              size: 16,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Purchasing Rate',
                                style: GoogleFonts.outfit(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (_isSheetsSupported) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('input_purchase_rate_sheet'),
                                  controller: _sheetRateController,
                                  focusNode: _sheetRateFocusNode,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Rate / Sheet (₹) *',
                                    hintText: 'e.g. 100.00',
                                    prefixIcon: const Icon(
                                      LucideIcons.indianRupee,
                                      size: 15,
                                    ),
                                    errorText: _rateError != null ? '' : null,
                                  ),
                                  onChanged: _onSheetRateChanged,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('input_purchase_rate_unit'),
                                  controller: _unitRateController,
                                  focusNode: _unitRateFocusNode,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Rate / Unit (₹) *',
                                    hintText: 'e.g. 10.00',
                                    prefixIcon: const Icon(
                                      LucideIcons.indianRupee,
                                      size: 15,
                                    ),
                                    errorText: _rateError,
                                  ),
                                  onChanged: _onUnitRateChanged,
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          TextFormField(
                            key: const Key('input_purchase_rate_unit'),
                            controller: _unitRateController,
                            focusNode: _unitRateFocusNode,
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
                                size: 16,
                              ),
                              errorText: _rateError,
                            ),
                            onChanged: _onUnitRateChanged,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 5. LIVE TOTAL SUMMARY CARD
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primaryDark,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Total Quantity',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_calculatedTotalUnits.toInt()} units',
                                style: GoogleFonts.outfit(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                'Item Total',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                CurrencyFormatter.format(_calculatedLineTotal),
                                style: GoogleFonts.outfit(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.cyanVibrant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),

          // -------------------------------------------------------------
          // PINNED BOTTOM ACTION BAR (ADD TO CART ALWAYS VISIBLE - §2, §3)
          // -------------------------------------------------------------
          Container(
            padding: EdgeInsets.fromLTRB(16, 10, 16, math.max(bottomInset, 12)),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    key: const Key('btn_purchase_add_to_cart'),
                    onPressed: _handleAddToCart,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.shoppingCart, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            'ADD TO CART',
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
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
      ),
    );
  }

  Widget _buildQuantitySpinner({
    required TextEditingController controller,
    required FocusNode focusNode,
    required VoidCallback onIncrement,
    required VoidCallback onDecrement,
    required String keyPrefix,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          IconButton(
            key: Key('${keyPrefix}_minus'),
            icon: const Icon(LucideIcons.minus, size: 16),
            onPressed: onDecrement,
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(),
            color: AppColors.textPrimary,
          ),
          Expanded(
            child: TextField(
              key: Key('${keyPrefix}_input'),
              controller: controller,
              focusNode: focusNode,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: GoogleFonts.outfit(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryDark,
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 8),
              ),
              onChanged: (_) {
                if (_quantityError != null) {
                  setState(() => _quantityError = null);
                }
                setState(() {});
              },
            ),
          ),
          IconButton(
            key: Key('${keyPrefix}_plus'),
            icon: const Icon(LucideIcons.plus, size: 16),
            onPressed: onIncrement,
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(),
            color: AppColors.primaryDark,
          ),
        ],
      ),
    );
  }
}
