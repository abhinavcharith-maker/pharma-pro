import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/models/receipt_extracted_item.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/indian_date_formatter.dart';
import 'new_purchase_screen.dart';

/// Review Screen for Scanned Receipts and Uploaded Documents (§16, §17, §18)
class ReceiptReviewScreen extends ConsumerStatefulWidget {
  final SupplierSummary supplier;
  final List<ReceiptExtractedItem> initialItems;
  final String sourceTitle;
  final String? sessionId;
  final String? invoiceNumber;
  final DateTime? invoiceDate;
  final DateTime? sessionCreatedAt;
  final List<int> initialStagedMedicineIds;

  const ReceiptReviewScreen({
    super.key,
    required this.supplier,
    required this.initialItems,
    this.sourceTitle = 'Scanned Receipt',
    this.sessionId,
    this.invoiceNumber,
    this.invoiceDate,
    this.sessionCreatedAt,
    this.initialStagedMedicineIds = const [],
  });

  @override
  ConsumerState<ReceiptReviewScreen> createState() =>
      _ReceiptReviewScreenState();
}

class _ReceiptReviewScreenState extends ConsumerState<ReceiptReviewScreen> {
  late List<ReceiptExtractedItem> _items;
  final Set<int> _stagedMedicineIds = {};
  int _selectedFilterIndex = 0; // 0: All, 1: Matched, 2: Batch Required, 3: Unrecognized, 4: Needs Review
  Timer? _persistDebounceTimer;
  bool _isDiscarded = false;
  late final DateTime _sessionCreatedAt;
  String? _invoiceNumber;
  DateTime? _invoiceDate;

  final Map<String, TextEditingController> _sheetRateControllers = {};
  final Map<String, TextEditingController> _unitRateControllers = {};
  final Map<String, TextEditingController> _sheetsQtyControllers = {};
  final Map<String, TextEditingController> _unitsQtyControllers = {};
  final Map<String, TextEditingController> _unitsPerSheetControllers = {};
  final Map<String, TextEditingController> _sellingSheetControllers = {};
  final Map<String, TextEditingController> _sellingUnitControllers = {};
  final Set<String> _editedSellingPriceItemIds = {};
  final Set<String> _editedUpsItemIds = {};

  @override
  void initState() {
    super.initState();
    _sessionCreatedAt = widget.sessionCreatedAt ?? DateTime.now();
    _invoiceNumber = widget.invoiceNumber;
    _invoiceDate = widget.invoiceDate != null
        ? DateTime(
            widget.invoiceDate!.year,
            widget.invoiceDate!.month,
            widget.invoiceDate!.day,
          )
        : null;
    _stagedMedicineIds.addAll(widget.initialStagedMedicineIds);
    _items = List.from(widget.initialItems);
    for (final item in _items) {
      _syncItemControllers(item, force: true);
    }
  }

  Future<void> _persistSessionNow() async {
    final sessionId = widget.sessionId;
    if (sessionId == null || _isDiscarded) return;
    _persistDebounceTimer?.cancel();
    try {
      final db = ref.read(databaseProvider);
      final activeItems = _items.where((i) => !i.isIgnored).toList();
      if (activeItems.isEmpty) {
        await PendingAiInvoiceSessionStore.removeSession(db, sessionId);
      } else {
        await PendingAiInvoiceSessionStore.upsertSession(
          db,
          PendingAiInvoiceSession(
            sessionId: sessionId,
            supplierId: widget.supplier.supplier.id,
            supplierName: widget.supplier.supplier.name,
            sourceTitle: widget.sourceTitle,
            invoiceNumber: _invoiceNumber,
            invoiceDate: _invoiceDate,
            createdAt: _sessionCreatedAt,
            updatedAt: DateTime.now(),
            serializedItems: _items
                .map(PendingAiInvoiceSessionStore.serializeItem)
                .toList(),
            stagedMedicineIds: _stagedMedicineIds.toList(),
          ),
        );
      }
      if (mounted) {
        ref.invalidate(pendingAiSessionsProvider);
      }
    } catch (_) {}
  }

  void _scheduleSessionPersist() {
    if (widget.sessionId == null || _isDiscarded) return;
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      _persistSessionNow();
    });
  }

  @override
  void dispose() {
    if (_persistDebounceTimer?.isActive == true && !_isDiscarded) {
      _persistDebounceTimer?.cancel();
      _persistSessionNow();
    } else {
      _persistDebounceTimer?.cancel();
    }
    for (final c in _sheetRateControllers.values) {
      c.dispose();
    }
    for (final c in _unitRateControllers.values) {
      c.dispose();
    }
    for (final c in _sheetsQtyControllers.values) {
      c.dispose();
    }
    for (final c in _unitsQtyControllers.values) {
      c.dispose();
    }
    for (final c in _unitsPerSheetControllers.values) {
      c.dispose();
    }
    for (final c in _sellingSheetControllers.values) {
      c.dispose();
    }
    for (final c in _sellingUnitControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _formatRateText(double rate) {
    return rate > 0 ? rate.toStringAsFixed(2) : '0.00';
  }

  String _formatGstPercent(double g) {
    if (g % 1 == 0) return g.toInt().toString();
    return g
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  void _syncItemControllers(ReceiptExtractedItem item, {bool force = false}) {
    final med = item.matchedMedicine;
    final isIndividual =
        med != null ? (med.soldAs == 'units') : item.isIndividualUnit;
    var dbUpsUpdated = false;
    if (med != null) {
      if (isIndividual) {
        if (item.unitsPerSheet != 1 || !item.isIndividualUnit) {
          item.isIndividualUnit = true;
          item.unitsPerSheet = 1;
          item.sheetRate = 0.0;
          item.totalUnits = item.units.toDouble();
          dbUpsUpdated = true;
        }
      } else if (med.unitsPerSheet > 0 && item.unitsPerSheet != med.unitsPerSheet) {
        item.isIndividualUnit = false;
        item.unitsPerSheet = med.unitsPerSheet;
        if (item.sheetRate > 0) {
          item.unitRate = item.sheetRate / med.unitsPerSheet;
        } else if (item.unitRate > 0) {
          item.sheetRate = item.unitRate * med.unitsPerSheet;
        }
        item.recalculate();
        dbUpsUpdated = true;
      }
    }
    final forceOrDbSync = force || dbUpsUpdated;
    final resolvedUps = isIndividual
        ? 0
        : (med != null && med.unitsPerSheet > 0
              ? med.unitsPerSheet
              : (item.unitsPerSheet > 0
                    ? item.unitsPerSheet
                    : (med?.unitsPerSheet ?? 0)));

    final sheetRateVal = item.sheetRate > 0 ? item.sheetRate : item.unitRate;
    final sheetText = _formatRateText(sheetRateVal);
    final unitText = _formatRateText(item.unitRate);
    final upsText = '$resolvedUps';

    final double sellingSheetVal;
    final double sellingUnitVal;
    if (isIndividual) {
      sellingSheetVal = 0.0;
      sellingUnitVal = item.mrp > 0
          ? item.mrp
          : ((med != null && med.sellingPrice > 0) ? med.sellingPrice : 0.0);
    } else {
      if (item.mrp > 0) {
        sellingSheetVal = item.mrp;
        sellingUnitVal = resolvedUps > 0 ? (item.mrp / resolvedUps) : 0.0;
      } else if (med != null && med.sellingPrice > 0) {
        sellingUnitVal = med.sellingPrice;
        sellingSheetVal =
            resolvedUps > 0 ? (med.sellingPrice * resolvedUps) : med.sellingPrice;
      } else {
        sellingSheetVal = 0.0;
        sellingUnitVal = 0.0;
      }
    }
    final sellingSheetText = _formatRateText(sellingSheetVal);
    final sellingUnitText = _formatRateText(sellingUnitVal);

    _sheetRateControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: sheetText),
    );
    _unitRateControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: unitText),
    );
    _sheetsQtyControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: '${item.sheets}'),
    );
    _unitsQtyControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: '${item.units}'),
    );
    _unitsPerSheetControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: upsText),
    );
    _sellingSheetControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: sellingSheetText),
    );
    _sellingUnitControllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: sellingUnitText),
    );

    if (forceOrDbSync) {
      if (_sheetRateControllers[item.id]!.text != sheetText) {
        _sheetRateControllers[item.id]!.text = sheetText;
      }
      if (_unitRateControllers[item.id]!.text != unitText) {
        _unitRateControllers[item.id]!.text = unitText;
      }
      if (_sheetsQtyControllers[item.id]!.text != '${item.sheets}') {
        _sheetsQtyControllers[item.id]!.text = '${item.sheets}';
      }
      if (_unitsQtyControllers[item.id]!.text != '${item.units}') {
        _unitsQtyControllers[item.id]!.text = '${item.units}';
      }
      if (_unitsPerSheetControllers[item.id]!.text != upsText) {
        _unitsPerSheetControllers[item.id]!.text = upsText;
      }
      if (_sellingSheetControllers[item.id]!.text != sellingSheetText) {
        _sellingSheetControllers[item.id]!.text = sellingSheetText;
      }
      if (_sellingUnitControllers[item.id]!.text != sellingUnitText) {
        _sellingUnitControllers[item.id]!.text = sellingUnitText;
      }
    }
  }

  void _applyMatchedProfileToItem(ReceiptExtractedItem item, Medicine med) {
    item.matchedMedicine = med;
    item.isPrescriptionRequired = med.isPrescriptionRequired;
    _editedSellingPriceItemIds.remove(item.id);
    _editedUpsItemIds.remove(item.id);
    if (med.soldAs == 'units') {
      item.isIndividualUnit = true;
      item.unitsPerSheet = 1;
      if (item.sheets > 0 && item.units == 0) {
        item.units = item.sheets;
        item.sheets = 0;
      }
      if (item.unitRate <= 0 && item.sheetRate > 0) {
        item.unitRate = item.sheetRate;
      }
      item.sheetRate = 0.0;
      item.totalUnits = item.units.toDouble();
    } else {
      item.isIndividualUnit = false;
      final ups = med.unitsPerSheet > 0
          ? med.unitsPerSheet
          : (item.unitsPerSheet > 0 ? item.unitsPerSheet : 0);
      item.unitsPerSheet = ups;
      final calcUps = ups > 0 ? ups : 1;
      item.totalUnits = (item.sheets * calcUps + item.units).toDouble();
      if (ups > 0) {
        if (item.sheetRate > 0) {
          item.unitRate = item.sheetRate / ups;
        } else if (item.unitRate > 0) {
          item.sheetRate = item.unitRate * ups;
        }
      } else if (item.unitRate <= 0 && item.sheetRate > 0) {
        item.unitRate = item.sheetRate;
      }
    }
    _syncItemControllers(item, force: true);
  }

  int get _matchedCount => _items
      .where((i) =>
          !i.isIgnored &&
          (i.category == ScannedResultCategory.matchedWithBatch ||
              i.category == ScannedResultCategory.matched))
      .length;

  int get _needsManualCount => _items
      .where((i) =>
          !i.isIgnored &&
          (i.category == ScannedResultCategory.batchRequired ||
              i.category == ScannedResultCategory.needsReview))
      .length;

  int get _notFoundCount => _items
      .where((i) =>
          !i.isIgnored && i.category == ScannedResultCategory.unrecognized)
      .length;

  double get _totalEstimatedAmount {
    double total = 0.0;
    for (final item in _items) {
      if (item.isIgnored) continue;
      total += item.billableLineTotal;
    }
    return total;
  }

  List<ReceiptExtractedItem> get _filteredItems {
    switch (_selectedFilterIndex) {
      case 1:
        return _items
            .where((i) =>
                !i.isIgnored &&
                (i.category == ScannedResultCategory.matchedWithBatch ||
                    i.category == ScannedResultCategory.matched))
            .toList();
      case 2:
        return _items
            .where((i) =>
                !i.isIgnored &&
                (i.category == ScannedResultCategory.batchRequired ||
                    i.category == ScannedResultCategory.needsReview))
            .toList();
      case 3:
        return _items
            .where((i) =>
                !i.isIgnored &&
                i.category == ScannedResultCategory.unrecognized)
            .toList();
      default:
        return _items.where((i) => !i.isIgnored).toList();
    }
  }

  Future<void> _autoCreateMissingProfiles(
    List<ReceiptExtractedItem> unmatchedItems,
  ) async {
    final db = ref.read(databaseProvider);

    for (final item in unmatchedItems) {
      final cleanName = item.extractedName.trim();
      if (cleanName.isEmpty) continue;

      final hsn = item.hsnCode?.trim();
      final hasHsn = hsn != null && hsn.isNotEmpty;
      final gst = item.gstPercentage;

      final isIndividual = item.isIndividualUnit ||
          (item.sheets == 0 && item.unitsPerSheet <= 0 && item.units > 0);
      final soldAs = isIndividual ? 'units' : 'sheets';
      final ups = isIndividual
          ? 1
          : (item.unitsPerSheet > 0 ? item.unitsPerSheet : 0);

      final double unitPurchaseRate;
      if (isIndividual) {
        unitPurchaseRate =
            item.unitRate > 0 ? item.unitRate : item.sheetRate;
      } else {
        unitPurchaseRate = item.unitRate > 0
            ? item.unitRate
            : (ups > 0 ? (item.sheetRate / ups) : item.sheetRate);
      }

      final double sellingUnitPrice;
      if (item.mrp <= 0) {
        sellingUnitPrice = 0.0;
      } else if (isIndividual) {
        sellingUnitPrice = item.mrp;
      } else if (ups > 0) {
        sellingUnitPrice = item.mrp / ups;
      } else {
        sellingUnitPrice = item.mrp;
      }

      final existing = await db.findMedicineByIdentity(cleanName);
      final int medId;
      if (existing != null && AppDatabase.isOperationalMedicine(existing)) {
        medId = existing.id;
        if (hasHsn || gst != null) {
          await db.updateMedicineHsnAndGst(
            medicineId: medId,
            hsnCode: hasHsn ? hsn : null,
            gstPercentage: gst,
          );
        }
      } else {
        medId = await db.addMedicineWithInitialStock(
          name: cleanName,
          placement: '',
          soldAs: soldAs,
          unitsPerSheet: ups,
          sellingPrice: sellingUnitPrice,
          minStockThreshold: 10.0,
          initialQuantity: 0.0,
          hsnCode: hasHsn ? hsn : null,
          gstPercentage: gst,
          isPrescriptionRequired: item.isPrescriptionRequired,
          purchasePrice: unitPurchaseRate,
        );
        _stagedMedicineIds.add(medId);
      }

      final createdMed = await db.getMedicineById(medId);
      if (createdMed != null) {
        _applyMatchedProfileToItem(item, createdMed);
        if (item.batchNumber == null || item.batchNumber!.trim().isEmpty) {
          item.batchNumber = 'BATCH-${createdMed.id}';
        }
        item.isBatchDetected = item.batchNumber!.trim().isNotEmpty;
        item.confidence = MatchConfidence.high;
        item.confidenceScore = 100.0;
        item.category = ScannedResultCategory.matchedWithBatch;
        item.statusMessage = 'Auto-created: ${createdMed.name}';
      }
    }

    // Also ensure already-matched items have a batch number if user confirmed auto-transfer
    for (final item in _items) {
      if (!item.isIgnored &&
          item.matchedMedicine != null &&
          (item.batchNumber == null || item.batchNumber!.trim().isEmpty)) {
        item.batchNumber = 'BATCH-${item.matchedMedicine!.id}';
        item.isBatchDetected = true;
        item.category = ScannedResultCategory.matchedWithBatch;
      }
    }

    ref.invalidate(storageMedicinesStreamProvider);
    ref.invalidate(sellMedicinesStreamProvider);
    ref.invalidate(purchaseMedicinesStreamProvider);
    if (mounted) setState(() {});
  }

  Future<void> _transferToPurchaseOrder() async {
    HapticFeedback.mediumImpact();

    final activeItems = _items.where((i) => !i.isIgnored).toList();
    if (activeItems.isEmpty) return;

    // 1. Check if any active items are unmatched / haven't had profiles created yet
    final unmatchedItems =
        activeItems.where((i) => i.matchedMedicine == null).toList();

    if (unmatchedItems.isNotEmpty) {
      final matchedCount = activeItems.length - unmatchedItems.length;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dCtx) => AlertDialog(
          key: const Key('dialog_auto_create_transfer_warning'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: const Icon(
                  LucideIcons.alertTriangle,
                  color: Color(0xFFD97706),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Auto-Create Medicines?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'All the medicines you see will be automatically created with the details that was mentioned. Check again.',
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• ${unmatchedItems.length} unmatched item(s) will be created as new medicine profiles and added to Medicine Storage with their batch quantities on confirmation.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (matchedCount > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '• $matchedCount matched medicine(s) will receive their extracted quantity in their corresponding batch.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          actions: [
            OutlinedButton(
              key: const Key('btn_cancel_auto_create_transfer'),
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: const Text('Check Again'),
            ),
            ElevatedButton(
              key: const Key('btn_confirm_auto_create_transfer'),
              onPressed: () => Navigator.of(dCtx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryVibrant,
                foregroundColor: Colors.white,
              ),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;
      await _autoCreateMissingProfiles(unmatchedItems);
      if (!mounted) return;
    } else {
      // Check if any matched item is missing a batch number (§10)
      final itemsMissingBatch = activeItems
          .where((i) => i.batchNumber == null || i.batchNumber!.trim().isEmpty)
          .toList();

      if (itemsMissingBatch.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${itemsMissingBatch.length} item(s) are missing batch numbers. Please enter batch numbers before proceeding.',
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
        setState(() => _selectedFilterIndex = 2); // Switch to Batch Required tab
        return;
      }
    }

    // Sync any inline edited Units Per Sheet or Selling Price on matched profiles
    final db = ref.read(databaseProvider);
    for (final item in activeItems) {
      final med = item.matchedMedicine;
      if (med == null) continue;
      final isIndiv = med.soldAs == 'units';
      final upsEdited =
          !isIndiv && med.unitsPerSheet <= 0 && item.unitsPerSheet > 0;
      final sellEdited =
          _editedSellingPriceItemIds.contains(item.id) ||
          (med.sellingPrice <= 0 && item.mrp > 0);
      if (upsEdited || sellEdited) {
        final effectiveUps = isIndiv
            ? 1
            : (item.unitsPerSheet > 0
                  ? item.unitsPerSheet
                  : med.unitsPerSheet);
        final double? newSellingUnit = sellEdited
            ? (isIndiv
                  ? item.mrp
                  : (effectiveUps > 0 ? (item.mrp / effectiveUps) : item.mrp))
            : null;
        await db.updateMedicinePackAndSellingPrice(
          medicineId: med.id,
          unitsPerSheet: (!isIndiv && upsEdited && effectiveUps > 0)
              ? effectiveUps
              : null,
          sellingPrice: newSellingUnit,
        );
        final refreshed = await db.getMedicineById(med.id);
        if (refreshed != null) {
          item.matchedMedicine = refreshed;
        }
      }
    }

    // 3. Convert into PurchaseCartItem objects
    final List<PurchaseCartItem> cartItems = [];
    for (final item in activeItems) {
      final med = item.matchedMedicine;
      if (med == null) continue;

      final expDate =
          item.expiryDate ?? DateTime.now().add(const Duration(days: 365));
      final ups = med.soldAs == 'units'
          ? 1
          : (item.unitsPerSheet > 0
                ? item.unitsPerSheet
                : (med.unitsPerSheet > 0 ? med.unitsPerSheet : 1));
      final totalBaseUnits = med.soldAs == 'units'
          ? (item.units > 0 ? item.units : item.sheets).toDouble()
          : (item.sheets * ups + item.units).toDouble();
      final lineTot = item.billableLineTotal;

      cartItems.add(
        PurchaseCartItem(
          medicine: med,
          batchNumber: item.batchNumber!.trim(),
          expiryDate: expDate,
          reminderMonths: item.reminderMonths,
          sheets: item.sheets,
          units: item.units,
          totalUnits: totalBaseUnits,
          unitRate: item.unitRate,
          sheetRate: item.sheetRate > 0 ? item.sheetRate : (item.unitRate * ups),
          lineTotal: lineTot,
          hsnCode: item.hsnCode,
          gstPercentage: item.gstPercentage,
        ),
      );
    }

    // Save latest edits before navigating to Purchase Order
    await _persistSessionNow();
    if (!mounted) return;

    // 4. Push to New Purchase Order screen with prepared cart items (§17, §33)
    final bool? confirmedOrder;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      confirmedOrder = await router.push<bool>(
        '/purchases/new',
        extra: {
          'supplier': widget.supplier,
          'cartItems': cartItems,
          if (widget.sessionId != null) 'pendingAiSessionId': widget.sessionId,
          if (_invoiceNumber != null && _invoiceNumber!.trim().isNotEmpty)
            'initialInvoiceNumber': _invoiceNumber!.trim(),
          if (_invoiceDate != null) 'initialPurchaseDate': _invoiceDate,
        },
      );
    } else {
      confirmedOrder = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => NewPurchaseScreen(
            initialSupplier: widget.supplier,
            cartItems: cartItems,
            pendingAiSessionId: widget.sessionId,
            initialInvoiceNumber: _invoiceNumber?.trim().isNotEmpty == true
                ? _invoiceNumber!.trim()
                : null,
            initialPurchaseDate: _invoiceDate,
          ),
        ),
      );
    }
    if (confirmedOrder == true && mounted) {
      final navRouter = GoRouter.maybeOf(context);
      if (navRouter != null) {
        navRouter.go('/suppliers');
      } else {
        Navigator.of(context).pop(true);
      }
    }
  }

  void _showMedicinePickerModal(ReceiptExtractedItem item) async {
    final db = ref.read(databaseProvider);
    final stockedMeds = await db.getCurrentlyStockedMedicines();
    final stockedIds = stockedMeds.map((m) => m.medicine.id).toSet();
    final allMeds = await db.getAllMedicines();
    final extraOperational = allMeds
        .where((m) =>
            !stockedIds.contains(m.id) && AppDatabase.isOperationalMedicine(m))
        .map((m) => MedicineWithStock(
              medicine: m,
              batches: const [],
              totalStock: m.inventoryQuantity,
            ))
        .toList()
      ..sort((a, b) => a.medicine.name.compareTo(b.medicine.name));
    final pickerList = [...stockedMeds, ...extraOperational];

    if (!mounted) return;

    final selectedMed = await showModalBottomSheet<Medicine?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ManualMedicinePickerSheet(
        stockedMedicines: pickerList,
      ),
    );

    if (selectedMed != null && mounted) {
      var effectiveMed = selectedMed;
      final trimmedHsn = item.hsnCode?.trim();
      final hasHsn = trimmedHsn != null && trimmedHsn.isNotEmpty;
      final hasGst = item.gstPercentage != null;
      if (hasHsn || hasGst) {
        await db.updateMedicineHsnAndGst(
          medicineId: selectedMed.id,
          hsnCode: hasHsn ? trimmedHsn : null,
          gstPercentage: item.gstPercentage,
        );
        effectiveMed = (await db.getMedicineById(selectedMed.id)) ?? selectedMed;
        ref.invalidate(storageMedicinesStreamProvider);
        ref.invalidate(sellMedicinesStreamProvider);
        ref.invalidate(purchaseMedicinesStreamProvider);
      }

      if (!mounted) return;
      setState(() {
        _applyMatchedProfileToItem(item, effectiveMed);

        item.confidence = MatchConfidence.high;
        item.confidenceScore = 95.0;
        if (item.batchNumber != null && item.batchNumber!.trim().isNotEmpty) {
          item.category = ScannedResultCategory.matchedWithBatch;
          item.statusMessage = 'Manually matched: ${effectiveMed.name}';
        } else {
          item.category = ScannedResultCategory.batchRequired;
          item.statusMessage =
              'Manually matched — Batch number not detected';
        }
      });
      await _persistSessionNow();
    }
  }

  void _showCreateMedicineProfileModal(ReceiptExtractedItem item) async {
    final db = ref.read(databaseProvider);

    final createResult =
        await showModalBottomSheet<({Medicine medicine, bool createdNew})?>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (ctx) => _CreateNewMedicineProfileSheet(
            item: item,
            db: db,
          ),
        );

    if (createResult != null && mounted) {
      final createdMed = createResult.medicine;
      if (createResult.createdNew) {
        _stagedMedicineIds.add(createdMed.id);
      }
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(purchaseMedicinesStreamProvider);
      setState(() {
        _applyMatchedProfileToItem(item, createdMed);

        item.confidence = MatchConfidence.high;
        item.confidenceScore = 100.0;
        if (item.batchNumber != null && item.batchNumber!.trim().isNotEmpty) {
          item.category = ScannedResultCategory.matchedWithBatch;
          item.statusMessage = createResult.createdNew
              ? 'Profile created: ${createdMed.name}'
              : 'Matched existing profile: ${createdMed.name}';
        } else {
          item.category = ScannedResultCategory.batchRequired;
          item.statusMessage = createResult.createdNew
              ? 'Profile created — Batch number not detected'
              : 'Matched existing profile — Batch number not detected';
        }
      });
      await _persistSessionNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredItems;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Review Scanned Purchase',
              style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '${widget.supplier.supplier.name} • ${widget.sourceTitle}',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.surface,
        elevation: 0,
        actions: [
          TextButton(
            key: const Key('btn_discard_review_session'),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (dCtx) => AlertDialog(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.xl),
                  ),
                  title: Text(
                    'Discard Session?',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
                  ),
                  content: Text(
                    'Discard this invoice session for ${widget.supplier.supplier.name}? Unconfirmed extracted items and temporary medicine profiles created in this session will be removed.',
                    style: GoogleFonts.inter(fontSize: 13),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dCtx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      key: const Key('btn_confirm_discard_review_session'),
                      onPressed: () => Navigator.of(dCtx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.error,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Discard'),
                    ),
                  ],
                ),
              );
              if (confirm != true) return;

              // Discard temporary scanned items and delete pending AI session (§1, §13, §6)
              _isDiscarded = true;
              _persistDebounceTimer?.cancel();
              final db = ref.read(databaseProvider);
              for (final id in _stagedMedicineIds) {
                try {
                  final m = await db.getMedicineById(id);
                  if (m != null && m.inventoryQuantity <= 0) {
                    await db.deleteMedicine(id);
                  }
                } catch (_) {}
              }
              if (widget.sessionId != null) {
                await PendingAiInvoiceSessionStore.removeSession(
                  db,
                  widget.sessionId!,
                );
                ref.invalidate(pendingAiSessionsProvider);
              }
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            child: Text(
              'Discard',
              style: GoogleFonts.inter(
                color: AppColors.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // 0. EXTRACTED INVOICE NUMBER & BILL TIMESTAMP HEADER STRIP
          _buildInvoiceMetaStrip(),

          // 1. CATEGORY FILTER TABS (§16)
          _buildCategoryFilterBar(),

          // 2. SUMMARY / WARNING BANNER
          if (_needsManualCount > 0 || _notFoundCount > 0)
            _buildWarningNoticeBanner(),

          // 3. EXTRACTED ITEMS LIST
          Expanded(
            child: filtered.isEmpty
                ? _buildEmptyState()
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      120 + MediaQuery.viewPaddingOf(context).bottom,
                    ),
                    physics: const BouncingScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (ctx, idx) => _buildItemCard(filtered[idx]),
                  ),
          ),
        ],
      ),
      // 4. PINNED BOTTOM ACTION BAR
      bottomNavigationBar: _buildBottomActionBar(),
    );
  }

  Future<void> _showEditInvoiceMetaDialog() async {
    final invCtrl = TextEditingController(text: _invoiceNumber ?? '');
    var pickedDate = _invoiceDate;

    final result = await showDialog<({String? inv, DateTime? dt})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final dtLabel = pickedDate != null
              ? DateFormat('dd MMM yyyy').format(pickedDate!)
              : 'Tap to select bill date';
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            title: Text(
              'Supplier Invoice Details',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    key: const Key('input_review_invoice_number'),
                    controller: invCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Invoice Number',
                      hintText: 'e.g. INV-2026-441',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Bill Date',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    key: const Key('btn_review_pick_invoice_date'),
                    onTap: () async {
                      final now = DateTime.now();
                      final init = pickedDate ?? now;
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: init,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (d == null || !ctx.mounted) return;
                      setDlgState(() {
                        pickedDate = DateTime(d.year, d.month, d.day);
                      });
                    },
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.calendarClock,
                            size: 16,
                            color: AppColors.primaryDark,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              dtLabel,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: pickedDate != null
                                    ? AppColors.textPrimary
                                    : AppColors.textMuted,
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
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                key: const Key('btn_review_save_invoice_meta'),
                onPressed: () {
                  final trimmed = invCtrl.text.trim();
                  Navigator.of(ctx).pop((
                    inv: trimmed.isEmpty ? null : trimmed,
                    dt: pickedDate,
                  ));
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    invCtrl.dispose();

    if (result != null && mounted) {
      setState(() {
        _invoiceNumber = result.inv;
        _invoiceDate = result.dt;
      });
      await _persistSessionNow();
    }
  }

  Widget _buildInvoiceMetaStrip() {
    final invLabel =
        (_invoiceNumber != null && _invoiceNumber!.trim().isNotEmpty)
            ? _invoiceNumber!.trim()
            : 'Not detected';
    final dateLabel = _invoiceDate != null
        ? DateFormat('dd MMM yyyy').format(_invoiceDate!)
        : 'Not detected';
    return Container(
      width: double.infinity,
      color: AppColors.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Row(
        children: [
          const Icon(
            LucideIcons.fileText,
            size: 13,
            color: AppColors.primaryDark,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Inv: $invLabel  •  Bill: $dateLabel',
              key: const Key('txt_review_invoice_meta'),
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            key: const Key('btn_review_edit_invoice_meta'),
            onTap: _showEditInvoiceMetaDialog,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                'Edit',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryFilterBar() {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          children: [
            _buildTabChip(0, 'All (${_items.where((i) => !i.isIgnored).length})'),
            const SizedBox(width: 8),
            _buildTabChip(1, 'MATCHED MEDICINES ($_matchedCount)', color: AppColors.success),
            const SizedBox(width: 8),
            _buildTabChip(
              2,
              'NEEDS MANUAL MATCHING ($_needsManualCount)',
              color: AppColors.warning,
              hasAlert: _needsManualCount > 0,
            ),
            const SizedBox(width: 8),
            _buildTabChip(
              3,
              'MEDICINES NOT FOUND ($_notFoundCount)',
              color: const Color(0xFF6366F1),
              hasAlert: _notFoundCount > 0,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabChip(
    int index,
    String label, {
    Color? color,
    bool hasAlert = false,
  }) {
    final isSelected = _selectedFilterIndex == index;
    final activeColor = color ?? AppColors.primary;

    return ChoiceChip(
      selected: isSelected,
      onSelected: (_) => setState(() => _selectedFilterIndex = index),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasAlert) ...[
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                color: AppColors.warning,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : AppColors.textPrimary,
            ),
          ),
        ],
      ),
      selectedColor: activeColor,
      backgroundColor: AppColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(
          color: isSelected ? activeColor : AppColors.border,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
  }

  Widget _buildWarningNoticeBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.alertTriangle, size: 18, color: Color(0xFFD97706)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _needsManualCount > 0
                  ? '$_needsManualCount item(s) need manual matching before proceeding.'
                  : '$_notFoundCount item(s) were not found. Match them or uncheck to skip.',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItemCard(ReceiptExtractedItem item) {
    final isBatchMissing =
        item.batchNumber == null || item.batchNumber!.trim().isEmpty;
    final isUnmatched = item.matchedMedicine == null;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(
          color: isBatchMissing
              ? AppColors.warning.withValues(alpha: 0.6)
              : (isUnmatched
                  ? const Color(0xFF6366F1).withValues(alpha: 0.4)
                  : AppColors.border),
          width: isBatchMissing ? 1.5 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Status Badge & Action Controls Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: _buildCategoryBadge(item)),
              const SizedBox(width: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(LucideIcons.trash2, size: 16),
                    color: AppColors.textSecondary,
                    onPressed: () {
                      setState(() => item.isIgnored = true);
                      _persistSessionNow();
                    },
                    tooltip: 'Remove / Ignore',
                    constraints: const BoxConstraints(),
                    padding: const EdgeInsets.all(4),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 2. Extracted Medicine Name & Meta
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.extractedName,
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (item.rawLine != item.extractedName) ...[
                      const SizedBox(height: 2),
                      Text(
                        'OCR: "${item.rawLine}"',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if ((item.hsnCode != null &&
                            item.hsnCode!.trim().isNotEmpty) ||
                        item.gstPercentage != null ||
                        item.mrp > 0 ||
                        item.freeQuantity > 0 ||
                        item.unitsPerSheet > 0 ||
                        (item.packRaw != null &&
                            item.packRaw!.trim().isNotEmpty) ||
                        item.isIndividualUnit) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (item.isIndividualUnit)
                            Container(
                              key: Key('chip_review_pack_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                (item.packRaw != null &&
                                        item.packRaw!.trim().isNotEmpty)
                                    ? 'Pack: ${item.packRaw!.trim()} (Unit)'
                                    : 'Individual Unit',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            )
                          else if (item.unitsPerSheet > 0)
                            Container(
                              key: Key('chip_review_pack_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                '${item.unitsPerSheet} / sheet',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          if (item.mrp > 0)
                            Container(
                              key: Key('chip_review_mrp_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border:
                                    Border.all(color: const Color(0xFFBBF7D0)),
                              ),
                              child: Text(
                                'MRP: ₹${_formatRateText(item.mrp)}',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF15803D),
                                ),
                              ),
                            ),
                          if (item.freeQuantity > 0)
                            Container(
                              key: Key('chip_review_free_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border:
                                    Border.all(color: const Color(0xFFFDE68A)),
                              ),
                              child: Text(
                                'Incl. +${item.freeQuantity} Free',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF92400E),
                                ),
                              ),
                            ),
                          if (item.hsnCode != null &&
                              item.hsnCode!.trim().isNotEmpty)
                            Container(
                              key: Key('chip_review_hsn_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                'HSN: ${item.hsnCode!.trim()}',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          if (item.gstPercentage != null)
                            Container(
                              key: Key('chip_review_gst_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.sm),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                'GST: ${_formatGstPercent(item.gstPercentage!)}%',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 3. Matched Medicine Identity or Unmatched Action Card (§15)
          if (item.matchedMedicine != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Row(
                children: [
                  const Icon(LucideIcons.checkCircle2,
                      size: 14, color: Color(0xFF16A34A)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Matched: ${item.matchedMedicine!.name}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF15803D),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  InkWell(
                    onTap: () => _showMedicinePickerModal(item),
                    child: Text(
                      'Change',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: const Color(0xFFC7D2FE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.helpCircle,
                          size: 14, color: Color(0xFF4F46E5)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Not found in existing medicine database',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF3730A3),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        key: Key('btn_match_existing_${item.id}'),
                        onPressed: () => _showMedicinePickerModal(item),
                        icon: const Icon(LucideIcons.search, size: 13),
                        label: const Text('Match to Existing'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4F46E5),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          textStyle: GoogleFonts.inter(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                      ElevatedButton.icon(
                        key: Key('btn_create_new_profile_${item.id}'),
                        onPressed: () => _showCreateMedicineProfileModal(item),
                        icon: const Icon(LucideIcons.plusCircle, size: 13),
                        label: const Text('Create New Medicine Profile'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          textStyle: GoogleFonts.inter(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                      OutlinedButton(
                        key: Key('btn_ignore_${item.id}'),
                        onPressed: () {
                          setState(() => item.isIgnored = true);
                          _persistSessionNow();
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          side: const BorderSide(color: Color(0xFFC7D2FE)),
                          textStyle: GoogleFonts.inter(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        child: const Text('Ignore Item'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Profile Mode:',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF3730A3),
                        ),
                      ),
                      ChoiceChip(
                        key: Key('chip_review_mode_sheets_${item.id}'),
                        label: const Text('Units / Sheet'),
                        selected: !item.isIndividualUnit,
                        visualDensity: VisualDensity.compact,
                        labelStyle: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (selected) {
                          if (!selected || !item.isIndividualUnit) return;
                          setState(() {
                            item.isIndividualUnit = false;
                            if (item.units > 0 && item.sheets == 0) {
                              item.sheets = item.units;
                              item.units = 0;
                            }
                            if (item.sheetRate <= 0 && item.unitRate > 0) {
                              item.sheetRate = item.unitsPerSheet > 0
                                  ? (item.unitRate * item.unitsPerSheet)
                                  : item.unitRate;
                            }
                            final calcUps =
                                item.unitsPerSheet > 0 ? item.unitsPerSheet : 1;
                            item.totalUnits =
                                (item.sheets * calcUps + item.units).toDouble();
                            _syncItemControllers(item, force: true);
                          });
                          _scheduleSessionPersist();
                        },
                      ),
                      ChoiceChip(
                        key: Key('chip_review_mode_units_${item.id}'),
                        label: const Text('Single Unit'),
                        selected: item.isIndividualUnit,
                        visualDensity: VisualDensity.compact,
                        labelStyle: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (selected) {
                          if (!selected || item.isIndividualUnit) return;
                          setState(() {
                            item.isIndividualUnit = true;
                            if (item.sheets > 0 && item.units == 0) {
                              item.units = item.sheets;
                              item.sheets = 0;
                            }
                            if (item.unitRate <= 0 && item.sheetRate > 0) {
                              item.unitRate = item.sheetRate;
                            }
                            item.sheetRate = 0.0;
                            item.totalUnits = item.units.toDouble();
                            _syncItemControllers(item, force: true);
                          });
                          _scheduleSessionPersist();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),

          // PRESCRIPTION REQUIRED / SCHEDULE H / H1 SELECTOR
          _buildReviewPrescriptionSelector(item),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 12),

          // 4. EDITABLE FIELDS: Batch, Expiry, Quantity, Purchase Rate
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // BATCH NUMBER (CRITICAL FIELD §10)
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BATCH NUMBER *',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: isBatchMissing
                            ? AppColors.error
                            : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextFormField(
                      key: ValueKey('batch_field_${item.id}'),
                      initialValue: item.batchNumber ?? '',
                      decoration: InputDecoration(
                        hintText: 'Enter Batch',
                        hintStyle: GoogleFonts.inter(fontSize: 12),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          borderSide: BorderSide(
                            color: isBatchMissing
                                ? AppColors.error
                                : AppColors.border,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          borderSide: BorderSide(
                            color: isBatchMissing
                                ? AppColors.error
                                : AppColors.border,
                          ),
                        ),
                      ),
                      style: GoogleFonts.outfit(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                      onChanged: (val) {
                        item.batchNumber = val.trim();
                        item.isBatchDetected = val.trim().isNotEmpty;
                        if (val.trim().isNotEmpty &&
                            item.category == ScannedResultCategory.batchRequired) {
                          item.category = ScannedResultCategory.matchedWithBatch;
                        } else if (val.trim().isEmpty &&
                            item.matchedMedicine != null) {
                          item.category = ScannedResultCategory.batchRequired;
                        }
                        setState(() {});
                        _scheduleSessionPersist();
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),

              // EXPIRY DATE
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EXPIRY DATE',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextFormField(
                      key: ValueKey(
                        'expiry_${item.hashCode}_${item.expiryDate?.millisecondsSinceEpoch}',
                      ),
                      readOnly: true,
                      showCursor: false,
                      enableInteractiveSelection: false,
                      onTap: () async {
                        final picked = await IndianDateFormatter.pickMonthYear(
                          context: context,
                          initialDate: item.expiryDate,
                        );
                        if (picked != null) {
                          setState(() => item.expiryDate = picked);
                          _persistSessionNow();
                        }
                      },
                      initialValue: item.expiryDate != null
                          ? IndianDateFormatter.formatMonthYear(
                              item.expiryDate!,
                            )
                          : '',
                      keyboardType: TextInputType.none,
                      decoration: InputDecoration(
                        hintText: 'MM/YYYY',
                        hintStyle: GoogleFonts.inter(fontSize: 12),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(
                            LucideIcons.calendarDays,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          tooltip: 'Select Month & Year',
                          onPressed: () async {
                            final picked =
                                await IndianDateFormatter.pickMonthYear(
                              context: context,
                              initialDate: item.expiryDate,
                            );
                            if (picked != null) {
                              setState(() => item.expiryDate = picked);
                              _persistSessionNow();
                            }
                          },
                        ),
                      ),
                      style: GoogleFonts.outfit(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // QUANTITY, PACK SIZE, PURCHASE RATE & SELLING PRICE SECTION
          Builder(
            builder: (context) {
              _syncItemControllers(item);
              final med = item.matchedMedicine;
              final isMatched = med != null;
              final isIndividualUnit =
                  isMatched ? (med.soldAs == 'units') : item.isIndividualUnit;
              final effectiveUps = item.unitsPerSheet > 0
                  ? item.unitsPerSheet
                  : ((isMatched && !isIndividualUnit && med.unitsPerSheet > 0)
                        ? med.unitsPerSheet
                        : 1);
              final hasPositiveUps = !isIndividualUnit &&
                  (item.unitsPerSheet > 0 ||
                      (isMatched && med.unitsPerSheet > 0));
              final showBothSheetAndUnit = !isIndividualUnit && hasPositiveUps;
              final needsUpsInput = !isIndividualUnit && !hasPositiveUps;

              if (isIndividualUnit) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _buildReviewNumberField(
                            label: 'UNITS',
                            controller: _unitsQtyControllers[item.id]!,
                            digitsOnly: true,
                            onChanged: (val) {
                              item.units = int.tryParse(val) ?? 0;
                              item.totalUnits = item.units.toDouble();
                              setState(() {});
                              _scheduleSessionPersist();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildReviewNumberField(
                            fieldKey: Key('input_review_unit_rate_${item.id}'),
                            label: 'PUR. RATE / UNIT (₹)',
                            controller: _unitRateControllers[item.id]!,
                            valueColor: AppColors.primaryDark,
                            onChanged: (val) {
                              item.sheetRate = 0.0;
                              item.unitRate = double.tryParse(val) ?? 0.0;
                              setState(() {});
                              _scheduleSessionPersist();
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _buildReviewNumberField(
                      fieldKey: Key('input_review_selling_unit_${item.id}'),
                      label: 'SELLING / UNIT (₹)',
                      controller: _sellingUnitControllers[item.id]!,
                      valueColor: AppColors.success,
                      onChanged: (val) {
                        _editedSellingPriceItemIds.add(item.id);
                        item.mrp = double.tryParse(val.trim()) ?? 0.0;
                        setState(() {});
                        _scheduleSessionPersist();
                      },
                    ),
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _buildReviewNumberField(
                          label: 'SHEETS',
                          controller: _sheetsQtyControllers[item.id]!,
                          digitsOnly: true,
                          onChanged: (val) {
                            item.sheets = int.tryParse(val) ?? 0;
                            item.totalUnits =
                                (item.sheets * effectiveUps + item.units)
                                    .toDouble();
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildReviewNumberField(
                          label: 'UNITS',
                          controller: _unitsQtyControllers[item.id]!,
                          digitsOnly: true,
                          onChanged: (val) {
                            item.units = int.tryParse(val) ?? 0;
                            item.totalUnits =
                                (item.sheets * effectiveUps + item.units)
                                    .toDouble();
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildReviewNumberField(
                          fieldKey:
                              Key('input_review_units_per_sheet_${item.id}'),
                          label: 'UNITS / SHEET',
                          controller: _unitsPerSheetControllers[item.id]!,
                          digitsOnly: true,
                          isLocked: isMatched &&
                              !isIndividualUnit &&
                              med.unitsPerSheet > 0,
                          highlightWarning: needsUpsInput,
                          onChanged: (val) {
                            if (isMatched &&
                                !isIndividualUnit &&
                                med.unitsPerSheet > 0) {
                              return;
                            }
                            final newUps = int.tryParse(val.trim()) ?? 0;
                            _editedUpsItemIds.add(item.id);
                            item.unitsPerSheet = newUps;
                            final calcUps = newUps > 0 ? newUps : 1;
                            item.totalUnits =
                                (item.sheets * calcUps + item.units).toDouble();
                            if (newUps > 0) {
                              if (item.sheetRate > 0) {
                                item.unitRate = item.sheetRate / newUps;
                                _unitRateControllers[item.id]?.text =
                                    _formatRateText(item.unitRate);
                              } else if (item.unitRate > 0) {
                                item.sheetRate = item.unitRate * newUps;
                                _sheetRateControllers[item.id]?.text =
                                    _formatRateText(item.sheetRate);
                              }
                              final currentSheetSell =
                                  double.tryParse(
                                    _sellingSheetControllers[item.id]
                                            ?.text
                                            .trim() ??
                                        '',
                                  ) ??
                                  0.0;
                              if (currentSheetSell > 0) {
                                item.mrp = currentSheetSell;
                                _sellingUnitControllers[item.id]?.text =
                                    _formatRateText(currentSheetSell / newUps);
                              } else {
                                final currentUnitSell =
                                    double.tryParse(
                                      _sellingUnitControllers[item.id]
                                              ?.text
                                              .trim() ??
                                          '',
                                    ) ??
                                    0.0;
                                if (currentUnitSell > 0) {
                                  item.mrp = currentUnitSell * newUps;
                                  _sellingSheetControllers[item.id]?.text =
                                      _formatRateText(item.mrp);
                                }
                              }
                            } else {
                              if (item.sheetRate > 0) {
                                item.unitRate = 0.0;
                                _unitRateControllers[item.id]?.text =
                                    _formatRateText(0.0);
                              }
                              _sellingUnitControllers[item.id]?.text =
                                  _formatRateText(0.0);
                            }
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildReviewNumberField(
                          fieldKey: Key('input_review_sheet_rate_${item.id}'),
                          label: 'PUR. RATE / SHEET (₹)',
                          controller: _sheetRateControllers[item.id]!,
                          valueColor: AppColors.primaryDark,
                          onChanged: (val) {
                            final sRate = double.tryParse(val) ?? 0.0;
                            item.sheetRate = sRate;
                            if (showBothSheetAndUnit) {
                              item.unitRate = sRate / effectiveUps;
                              final uStr = _formatRateText(item.unitRate);
                              if (_unitRateControllers[item.id]?.text != uStr) {
                                _unitRateControllers[item.id]?.text = uStr;
                              }
                            } else {
                              item.unitRate = effectiveUps > 0
                                  ? (sRate / effectiveUps)
                                  : 0.0;
                            }
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                      if (showBothSheetAndUnit) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildReviewNumberField(
                            fieldKey: Key('input_review_unit_rate_${item.id}'),
                            label: 'PUR. RATE / UNIT (₹)',
                            controller: _unitRateControllers[item.id]!,
                            valueColor: AppColors.primaryDark,
                            onChanged: (val) {
                              final uRate = double.tryParse(val) ?? 0.0;
                              item.unitRate = uRate;
                              item.sheetRate = uRate * effectiveUps;
                              final sStr = _formatRateText(item.sheetRate);
                              if (_sheetRateControllers[item.id]?.text !=
                                  sStr) {
                                _sheetRateControllers[item.id]?.text = sStr;
                              }
                              setState(() {});
                              _scheduleSessionPersist();
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildReviewNumberField(
                          fieldKey:
                              Key('input_review_selling_sheet_${item.id}'),
                          label: 'SELLING / SHEET (₹)',
                          controller: _sellingSheetControllers[item.id]!,
                          valueColor: AppColors.success,
                          onChanged: (val) {
                            final sSell = double.tryParse(val.trim()) ?? 0.0;
                            _editedSellingPriceItemIds.add(item.id);
                            item.mrp = sSell;
                            final uSell =
                                hasPositiveUps ? (sSell / effectiveUps) : 0.0;
                            final uStr = _formatRateText(uSell);
                            if (_sellingUnitControllers[item.id]?.text !=
                                uStr) {
                              _sellingUnitControllers[item.id]?.text = uStr;
                            }
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildReviewNumberField(
                          fieldKey:
                              Key('input_review_selling_unit_${item.id}'),
                          label: 'SELLING / UNIT (₹)',
                          controller: _sellingUnitControllers[item.id]!,
                          valueColor: AppColors.success,
                          onChanged: (val) {
                            final uSell = double.tryParse(val.trim()) ?? 0.0;
                            _editedSellingPriceItemIds.add(item.id);
                            final sSell = hasPositiveUps
                                ? (uSell * effectiveUps)
                                : uSell;
                            item.mrp = sSell;
                            final sStr = _formatRateText(sSell);
                            if (_sellingSheetControllers[item.id]?.text !=
                                sStr) {
                              _sellingSheetControllers[item.id]?.text = sStr;
                            }
                            setState(() {});
                            _scheduleSessionPersist();
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),

          // Total Units & Line Amount summary
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  (item.matchedMedicine?.soldAs == 'units' ||
                          item.isIndividualUnit)
                      ? 'Total: ${item.totalUnits.toInt()} units'
                      : (item.unitsPerSheet > 0
                          ? 'Total: ${item.totalUnits.toInt()} base units (${item.unitsPerSheet} / sheet)'
                          : 'Total: ${item.sheets > 0 ? '${item.sheets} sheet${item.sheets == 1 ? '' : 's'}' : '${item.totalUnits.toInt()} units'} (Units/sheet: 0)'),
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                CurrencyFormatter.format(item.billableLineTotal),
                style: GoogleFonts.outfit(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryVibrant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReviewPrescriptionSelector(ReceiptExtractedItem item) {
    final isMatched = item.matchedMedicine != null;
    final isRx = isMatched
        ? item.matchedMedicine!.isPrescriptionRequired
        : item.isPrescriptionRequired;

    Widget buildRxChip({
      required Key chipKey,
      required String label,
      required bool selected,
      required Color activeColor,
      required VoidCallback? onPick,
    }) {
      return ChoiceChip(
        key: chipKey,
        label: Text(label),
        selected: selected,
        onSelected: onPick == null ? null : (_) => onPick(),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return isMatched ? activeColor.withValues(alpha: 0.72) : activeColor;
          }
          return isMatched ? const Color(0xFFF1F5F9) : AppColors.surface;
        }),
        side: BorderSide(
          color: selected
              ? (isMatched ? activeColor.withValues(alpha: 0.72) : activeColor)
              : AppColors.border,
        ),
        labelStyle: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: selected
              ? Colors.white
              : (isMatched ? AppColors.textMuted : AppColors.textPrimary),
        ),
      );
    }

    return Container(
      key: Key('box_review_rx_${item.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isMatched ? const Color(0xFFF8FAFC) : AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      isRx ? LucideIcons.fileWarning : LucideIcons.fileCheck,
                      size: 13.5,
                      color: isRx ? AppColors.warning : AppColors.primary,
                    ),
                    Text(
                      'Prescription',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Container(
                      key: Key('badge_review_schedule_${item.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: isRx
                            ? AppColors.warning.withValues(alpha: 0.14)
                            : AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(
                          color: isRx
                              ? AppColors.warning.withValues(alpha: 0.4)
                              : AppColors.primary.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        isRx ? 'H / H1' : 'General Med',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: isRx ? const Color(0xFFB45309) : AppColors.primaryDark,
                        ),
                      ),
                    ),
                    if (isMatched)
                      Icon(
                        LucideIcons.lock,
                        size: 11.5,
                        key: Key('icon_locked_rx_${item.id}'),
                        color: AppColors.textSecondary,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  isMatched
                      ? 'Matched in Medicine Storage — locked'
                      : (isRx
                          ? 'YES = Schedule H / H1 medicine'
                          : 'NO = General medicine'),
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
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
              buildRxChip(
                chipKey: Key('chip_review_rx_yes_${item.id}'),
                label: 'YES',
                selected: isRx,
                activeColor: AppColors.warning,
                onPick: isMatched
                    ? null
                    : () {
                        if (item.isPrescriptionRequired) return;
                        setState(() => item.isPrescriptionRequired = true);
                        _scheduleSessionPersist();
                      },
              ),
              const SizedBox(width: 6),
              buildRxChip(
                chipKey: Key('chip_review_rx_no_${item.id}'),
                label: 'NO',
                selected: !isRx,
                activeColor: AppColors.primary,
                onPick: isMatched
                    ? null
                    : () {
                        if (!item.isPrescriptionRequired) return;
                        setState(() => item.isPrescriptionRequired = false);
                        _scheduleSessionPersist();
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReviewNumberField({
    Key? fieldKey,
    required String label,
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
    bool digitsOnly = false,
    bool highlightWarning = false,
    bool isLocked = false,
    Color? valueColor,
  }) {
    final borderColor =
        highlightWarning ? const Color(0xFFF59E0B) : AppColors.border;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: highlightWarning
                      ? const Color(0xFFB45309)
                      : AppColors.textSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isLocked) ...[
              const SizedBox(width: 3),
              Icon(
                LucideIcons.lock,
                size: 10,
                key: fieldKey != null
                    ? Key('icon_locked_${fieldKey.toString()}')
                    : null,
                color: AppColors.textSecondary,
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        TextFormField(
          key: fieldKey,
          controller: controller,
          readOnly: isLocked,
          enabled: !isLocked,
          keyboardType: digitsOnly
              ? TextInputType.number
              : const TextInputType.numberWithOptions(decimal: true),
          inputFormatters:
              digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(
            isDense: true,
            filled: highlightWarning || isLocked,
            fillColor: isLocked
                ? const Color(0xFFF1F5F9)
                : (highlightWarning ? const Color(0xFFFFFBEB) : null),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              borderSide: BorderSide(color: borderColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              borderSide: BorderSide(color: borderColor),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              borderSide: BorderSide(color: borderColor),
            ),
          ),
          style: GoogleFonts.outfit(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppColors.textPrimary,
          ),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildCategoryBadge(ReceiptExtractedItem item) {
    Color bg;
    Color fg;
    String label;
    IconData icon;

    switch (item.category) {
      case ScannedResultCategory.matchedWithBatch:
        if (item.isExistingBatch) {
          bg = const Color(0xFFEFF6FF);
          fg = const Color(0xFF1D4ED8);
          label = 'Existing Medicine + Existing Batch';
          icon = LucideIcons.layers;
        } else {
          bg = const Color(0xFFF0FDF4);
          fg = const Color(0xFF15803D);
          label = 'Matched with Batch';
          icon = LucideIcons.check;
        }
        break;
      case ScannedResultCategory.batchRequired:
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFFB45309);
        label = 'Batch Required';
        icon = LucideIcons.alertCircle;
        break;
      case ScannedResultCategory.unrecognized:
        bg = const Color(0xFFEEF2FF);
        fg = const Color(0xFF4338CA);
        label = 'Unrecognized / New Medicine';
        icon = LucideIcons.helpCircle;
        break;
      case ScannedResultCategory.needsReview:
        bg = const Color(0xFFFFF1F2);
        fg = const Color(0xFFBE123C);
        label = 'Needs Review';
        icon = LucideIcons.alertTriangle;
        break;
      default:
        bg = AppColors.surfaceElevated;
        fg = AppColors.textSecondary;
        label = 'Matched';
        icon = LucideIcons.check;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActionBar() {
    final validItems = _items.where((i) => !i.isIgnored).length;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
        boxShadow: [
          BoxShadow(
            color: Color(0x0C000000),
            blurRadius: 8,
            offset: Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            math.max(bottomInset, 12.0),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$validItems Items Selected',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        CurrencyFormatter.format(_totalEstimatedAmount),
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                flex: 3,
                child: ElevatedButton.icon(
                  key: const Key('btn_transfer_to_purchase_order'),
                  onPressed: validItems > 0 ? _transferToPurchaseOrder : null,
                  icon: const Icon(LucideIcons.arrowRight, size: 17),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Transfer to Purchase Order',
                      maxLines: 1,
                      softWrap: false,
                      style: GoogleFonts.outfit(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 46),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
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

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(LucideIcons.inbox,
              size: 48, color: AppColors.textSecondary),
          const SizedBox(height: 12),
          Text(
            'No items found in this category',
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Modal picker to manually match an extracted item to an existing medicine profile (§15)
class _ManualMedicinePickerSheet extends StatefulWidget {
  final List<MedicineWithStock> stockedMedicines;

  const _ManualMedicinePickerSheet({
    required this.stockedMedicines,
  });

  @override
  State<_ManualMedicinePickerSheet> createState() =>
      _ManualMedicinePickerSheetState();
}

class _ManualMedicinePickerSheetState
    extends State<_ManualMedicinePickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    // Requirement 2: Open with an EMPTY search field. Do NOT prefill with JSON medicine name.
    _searchController.text = '';
    _query = '';
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.stockedMedicines.where((item) {
      final med = item.medicine;
      final q = _query.toLowerCase().trim();
      if (q.isEmpty) return true;
      return med.name.toLowerCase().contains(q);
    }).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Select In-Stock Medicine Profile',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search currently stocked medicines...',
                prefixIcon: const Icon(LucideIcons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: AppColors.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
              ),
              onChanged: (val) => setState(() => _query = val),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.packageX,
                              size: 40, color: AppColors.textSecondary),
                          const SizedBox(height: 12),
                          Text(
                            'No stocked medicine profiles match your search',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: AppColors.border),
                    itemBuilder: (ctx, idx) {
                      final item = filtered[idx];
                      final med = item.medicine;
                      final stockDisplay = med.soldAs == 'sheets'
                          ? '${(item.totalStock / (med.unitsPerSheet > 0 ? med.unitsPerSheet : 1)).toStringAsFixed(med.unitsPerSheet > 1 && item.totalStock % med.unitsPerSheet != 0 ? 1 : 0)} sheets'
                          : '${item.totalStock.toInt()} units';
                      return Material(
                        color: Colors.transparent,
                        child: ListTile(
                          title: Text(
                            med.name,
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius:
                                  BorderRadius.circular(AppRadii.full),
                              border:
                                  Border.all(color: const Color(0xFFBBF7D0)),
                            ),
                            child: Text(
                              'In Stock: $stockDisplay',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF16A34A),
                              ),
                            ),
                          ),
                          onTap: () => Navigator.of(context).pop(med),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Dedicated form sheet to create a new medicine profile directly from the purchase review workflow (§5)
class _CreateNewMedicineProfileSheet extends StatefulWidget {
  final ReceiptExtractedItem item;
  final AppDatabase db;

  const _CreateNewMedicineProfileSheet({
    required this.item,
    required this.db,
  });

  @override
  State<_CreateNewMedicineProfileSheet> createState() =>
      _CreateNewMedicineProfileSheetState();
}

class _CreateNewMedicineProfileSheetState
    extends State<_CreateNewMedicineProfileSheet> {
  final _formKey = GlobalKey<FormState>();
  final _unitsPerSheetFieldKey = GlobalKey();
  final _quantityFieldKey = GlobalKey();

  late final TextEditingController _nameController;
  late final TextEditingController _unitsPerSheetController;
  late final TextEditingController _placementController;
  late final TextEditingController _quantityController;
  late final TextEditingController _ratePerSheetController;
  late final TextEditingController _sellingPricePerSheetController;
  late final TextEditingController _sellingPricePerUnitController;
  late final TextEditingController _minStockController;
  late final TextEditingController _hsnController;
  late final TextEditingController _gstController;
  late final TextEditingController _discountController;

  final _unitsPerSheetFocusNode = FocusNode();
  final _quantityFocusNode = FocusNode();
  final _discountFocusNode = FocusNode();
  String _soldAs = 'sheets';
  String _quantityMode = 'sheets';
  bool _isPrescriptionRequired = true;
  bool _isSubmitting = false;
  bool _hasAttemptedSubmit = false;
  bool _isUpdatingPrice = false;
  bool _hasEditedPurchaseRate = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _isPrescriptionRequired = item.isPrescriptionRequired;

    _nameController = TextEditingController(text: item.extractedName);

    final initialUps = item.unitsPerSheet > 0 ? item.unitsPerSheet : 0;
    _unitsPerSheetController = TextEditingController(
      text: initialUps > 0 ? '$initialUps' : '0',
    );

    _placementController = TextEditingController();

    if (item.isIndividualUnit ||
        (item.sheets <= 0 && item.units > 0 && initialUps <= 0)) {
      _quantityMode = 'units';
      _soldAs = 'units';
      _quantityController = TextEditingController(
        text: '${item.units > 0 ? item.units : 1}',
      );
    } else if (item.sheets > 0) {
      _quantityMode = 'sheets';
      _soldAs = 'sheets';
      _quantityController = TextEditingController(text: '${item.sheets}');
    } else {
      _quantityMode = 'sheets';
      _soldAs = 'sheets';
      _quantityController = TextEditingController(text: '1');
    }

    // Purchase rate initialization: per unit for individual items, per sheet for strips
    double initialPurchaseRate;
    if (_soldAs == 'units') {
      initialPurchaseRate =
          item.unitRate > 0 ? item.unitRate : item.sheetRate;
    } else {
      initialPurchaseRate = item.sheetRate;
      if (initialPurchaseRate <= 0 && item.unitRate > 0 && initialUps > 0) {
        initialPurchaseRate = item.unitRate * initialUps;
      }
    }
    _ratePerSheetController = TextEditingController(
      text: initialPurchaseRate > 0 ? initialPurchaseRate.toStringAsFixed(2) : '',
    );

    // Pre-fill extracted MRP per sheet (and per unit if pack size is known),
    // or default to '0' when MRP is 0.00 / not provided on the invoice.
    String formatPriceText(double val) {
      if (val <= 0) return '0';
      return val
          .toStringAsFixed(2)
          .replaceAll(RegExp(r'0+$'), '')
          .replaceAll(RegExp(r'\.$'), '');
    }

    final extractedMrp = item.mrp > 0 ? item.mrp : 0.0;
    if (extractedMrp > 0) {
      if (_soldAs == 'units') {
        _sellingPricePerSheetController = TextEditingController(text: '0');
        _sellingPricePerUnitController = TextEditingController(
          text: formatPriceText(extractedMrp),
        );
      } else {
        _sellingPricePerSheetController = TextEditingController(
          text: formatPriceText(extractedMrp),
        );
        _sellingPricePerUnitController = TextEditingController(
          text: initialUps > 0 ? formatPriceText(extractedMrp / initialUps) : '0',
        );
      }
    } else {
      _sellingPricePerSheetController = TextEditingController(text: '0');
      _sellingPricePerUnitController = TextEditingController(text: '0');
    }
    _minStockController = TextEditingController(text: '10');

    _hsnController = TextEditingController(text: item.hsnCode ?? '');

    String gstStr = '';
    if (item.gstPercentage != null) {
      final g = item.gstPercentage!;
      gstStr = (g % 1 == 0)
          ? g.toInt().toString()
          : g
              .toStringAsFixed(2)
              .replaceAll(RegExp(r'0+$'), '')
              .replaceAll(RegExp(r'\.$'), '');
    }
    _gstController = TextEditingController(text: gstStr);

    // Default discount = 0% (§5.D.12, §10.C)
    _discountController = TextEditingController(text: '0');

    // Auto-select text on focus so typing replaces immediately
    _unitsPerSheetFocusNode.addListener(() {
      if (_unitsPerSheetFocusNode.hasFocus) {
        _unitsPerSheetController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _unitsPerSheetController.text.length,
        );
      }
    });
    _quantityFocusNode.addListener(() {
      if (_quantityFocusNode.hasFocus) {
        _quantityController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _quantityController.text.length,
        );
      }
    });
    _discountFocusNode.addListener(() {
      if (_discountFocusNode.hasFocus) {
        _discountController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _discountController.text.length,
        );
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _unitsPerSheetController.dispose();
    _placementController.dispose();
    _quantityController.dispose();
    _ratePerSheetController.dispose();
    _sellingPricePerSheetController.dispose();
    _sellingPricePerUnitController.dispose();
    _minStockController.dispose();
    _hsnController.dispose();
    _gstController.dispose();
    _discountController.dispose();
    _unitsPerSheetFocusNode.dispose();
    _quantityFocusNode.dispose();
    _discountFocusNode.dispose();
    super.dispose();
  }

  void _syncSellingPriceFromSheet() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;

    final sheetVal = double.tryParse(_sellingPricePerSheetController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (sheetVal != null && sheetVal >= 0) {
        final unitVal = sheetVal / ups;
        _sellingPricePerUnitController.text = (unitVal % 1 == 0)
            ? unitVal.toInt().toString()
            : unitVal.toStringAsFixed(2);
      } else {
        _sellingPricePerUnitController.clear();
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _syncSellingPriceFromUnit() {
    if (_isUpdatingPrice || _soldAs != 'sheets') return;
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;

    final unitVal = double.tryParse(_sellingPricePerUnitController.text.trim());
    _isUpdatingPrice = true;
    try {
      if (unitVal != null && unitVal >= 0) {
        final sheetVal = unitVal * ups;
        _sellingPricePerSheetController.text = (sheetVal % 1 == 0)
            ? sheetVal.toInt().toString()
            : sheetVal.toStringAsFixed(2);
      } else {
        _sellingPricePerSheetController.clear();
      }
    } finally {
      _isUpdatingPrice = false;
    }
  }

  void _onUnitsPerSheetChanged() {
    final ups = int.tryParse(_unitsPerSheetController.text.trim()) ?? 0;
    if (ups <= 0) return;

    if (_sellingPricePerSheetController.text.isNotEmpty) {
      _syncSellingPriceFromSheet();
    } else if (_sellingPricePerUnitController.text.isNotEmpty) {
      _syncSellingPriceFromUnit();
    }

    // Re-verify rate per sheet if JSON provided unit rate
    if (_ratePerSheetController.text.isEmpty && widget.item.unitRate > 0) {
      final calculatedSheetRate = widget.item.unitRate * ups;
      _ratePerSheetController.text = calculatedSheetRate.toStringAsFixed(2);
    }
  }

  bool get _hasUnitsPerSheetError {
    if (!_hasAttemptedSubmit || _soldAs != 'sheets') return false;
    final p = int.tryParse(_unitsPerSheetController.text.trim());
    return p == null || p <= 0;
  }

  bool get _hasQuantityError {
    if (!_hasAttemptedSubmit) return false;
    final p = double.tryParse(_quantityController.text.trim());
    return p == null || p <= 0;
  }

  Future<void> _handleSave() async {
    setState(() => _hasAttemptedSubmit = true);
    if (!_formKey.currentState!.validate()) {
      GlobalKey? targetKey;
      FocusNode? targetFocus;
      if (_hasUnitsPerSheetError) {
        targetKey = _unitsPerSheetFieldKey;
        targetFocus = _unitsPerSheetFocusNode;
      } else if (_hasQuantityError) {
        targetKey = _quantityFieldKey;
        targetFocus = _quantityFocusNode;
      }
      if (targetKey?.currentContext != null) {
        await Scrollable.ensureVisible(
          targetKey!.currentContext!,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      targetFocus?.requestFocus();
      return;
    }

    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    final placement = _placementController.text.trim();
    final soldAs = _soldAs;

    final ups = soldAs == 'sheets'
        ? (int.tryParse(_unitsPerSheetController.text.trim()) ?? 0)
        : 1;

    if (soldAs == 'sheets' && ups <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter valid Units Per Sheet (> 0)'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final sellingUnit = soldAs == 'sheets'
        ? (double.tryParse(_sellingPricePerUnitController.text.trim()) ??
            ((double.tryParse(_sellingPricePerSheetController.text.trim()) ??
                    0.0) /
                ups))
        : (double.tryParse(_sellingPricePerUnitController.text.trim()) ?? 0.0);

    final enteredRate =
        double.tryParse(_ratePerSheetController.text.trim()) ?? 0.0;
    final double unitPurchaseRate;
    final double sheetPurchaseRate;
    if (soldAs == 'units') {
      unitPurchaseRate = enteredRate;
      sheetPurchaseRate = 0.0;
    } else {
      sheetPurchaseRate = enteredRate;
      unitPurchaseRate = ups > 0 ? (enteredRate / ups) : enteredRate;
    }

    final discount =
        double.tryParse(_discountController.text.trim()) ?? 0.0;
    final hsn = _hsnController.text.trim().isEmpty
        ? null
        : _hsnController.text.trim();
    final gst = double.tryParse(_gstController.text.trim());
    final minStock =
        (double.tryParse(_minStockController.text.trim()) ?? 10.0)
            .clamp(0.0, 1000000.0);
    final qty = double.tryParse(_quantityController.text.trim()) ?? 1.0;

    setState(() => _isSubmitting = true);

    try {
      // 1. Check if exact duplicate exists by name
      final existing = await widget.db.findMedicineByIdentity(name);
      final int medId;
      final bool createdNew;
      if (existing != null && AppDatabase.isOperationalMedicine(existing)) {
        medId = existing.id;
        createdNew = false;
        await widget.db.updateMedicineHsnAndGst(
          medicineId: existing.id,
          hsnCode: hsn,
          gstPercentage: gst,
        );
      } else {
        // 2. Insert new medicine profile (or promote untouched preloaded catalogue row)
        // with STAGED unconfirmed stock: initialQuantity = 0.0 (§5.E, §6)
        createdNew = true;
        medId = await widget.db.addMedicineWithInitialStock(
          name: name,
          placement: placement,
          soldAs: soldAs,
          unitsPerSheet: ups,
          sellingPrice: sellingUnit,
          minStockThreshold: minStock,
          initialQuantity: 0.0, // Staged, unconfirmed! Does not commit stock before confirmation
          hsnCode: hsn,
          gstPercentage: gst,
          discountPercent: discount.clamp(0.0, 100.0),
          isPrescriptionRequired: _isPrescriptionRequired,
          purchasePrice: unitPurchaseRate,
        );
      }

      final createdMed = await widget.db.getMedicineById(medId);
      if (createdMed == null) {
        throw Exception('Failed to load created medicine profile');
      }

      // 3. Update the extracted receipt item with newly created medicine metadata
      widget.item.matchedMedicine = createdMed;
      widget.item.unitsPerSheet = ups;
      if (soldAs == 'units') {
        widget.item.sheets = 0;
        widget.item.units = qty.toInt();
        widget.item.unitsPerSheet = 1;
        widget.item.totalUnits = widget.item.units.toDouble();
        widget.item.sheetRate = 0.0;
        widget.item.unitRate = unitPurchaseRate;
      } else {
        if (_quantityMode == 'sheets') {
          widget.item.sheets = qty.toInt();
          widget.item.units = 0;
          widget.item.totalUnits = (widget.item.sheets * ups).toDouble();
        } else {
          widget.item.sheets = 0;
          widget.item.units = qty.toInt();
          widget.item.totalUnits = widget.item.units.toDouble();
        }
        widget.item.sheetRate = sheetPurchaseRate;
        widget.item.unitRate = unitPurchaseRate;
      }
      widget.item.mrp = soldAs == 'sheets'
          ? (double.tryParse(_sellingPricePerSheetController.text.trim()) ??
              (ups > 0 ? sellingUnit * ups : sellingUnit))
          : sellingUnit;
      widget.item.hsnCode = hsn;
      widget.item.gstPercentage = gst;

      if (mounted) {
        Navigator.of(
          context,
        ).pop<({Medicine medicine, bool createdNew})>((
          medicine: createdMed,
          createdNew: createdNew,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  OutlineInputBorder _redErrorBorder() => OutlineInputBorder(
        borderRadius: AppRadii.mdBorder,
        borderSide: const BorderSide(color: AppColors.error, width: 2),
      );

  InputDecoration _validatedQuantityDecoration({
    required String labelText,
    required bool hasError,
    IconData? prefixIcon,
  }) {
    final redBorder = _redErrorBorder();
    return InputDecoration(
      labelText: labelText,
      hintText: '0',
      filled: true,
      fillColor: hasError ? const Color(0xFFFEF2F2) : null,
      labelStyle: hasError
          ? const TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)
          : null,
      prefixIcon: prefixIcon != null
          ? Icon(prefixIcon, size: 16, color: hasError ? AppColors.error : null)
          : null,
      enabledBorder: hasError ? redBorder : null,
      errorBorder: redBorder,
      focusedErrorBorder: redBorder,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.plusCircle,
                          size: 20, color: Color(0xFF059669)),
                      const SizedBox(width: 8),
                      Text(
                        'Create New Medicine Profile',
                        style: GoogleFonts.outfit(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20),
                    onPressed: () => Navigator.of(context).pop(null),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            // Form body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Medicine Name (prefilled from JSON, editable, required)
                      TextFormField(
                        key: const Key('input_create_med_name'),
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Medicine Name *',
                          hintText: 'Enter medicine name',
                          prefixIcon: Icon(LucideIcons.pill, size: 16),
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),

                      // 2. Sold As (Sheets vs Units)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Sold As: ',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          ChoiceChip(
                            key: const Key('chip_create_med_sold_as_sheets'),
                            label: const Text('Sheets / Strips'),
                            selected: _soldAs == 'sheets',
                            onSelected: (val) {
                              if (!val) return;
                              setState(() {
                                _soldAs = 'sheets';
                                _quantityMode = 'sheets';
                                if (!_hasEditedPurchaseRate) {
                                  final ups = int.tryParse(
                                        _unitsPerSheetController.text.trim(),
                                      ) ??
                                      widget.item.unitsPerSheet;
                                  final sRate = widget.item.sheetRate > 0
                                      ? widget.item.sheetRate
                                      : (ups > 0
                                          ? widget.item.unitRate * ups
                                          : widget.item.unitRate);
                                  _ratePerSheetController.text = sRate > 0
                                      ? sRate.toStringAsFixed(2)
                                      : '';
                                }
                              });
                            },
                          ),
                          ChoiceChip(
                            key: const Key('chip_create_med_sold_as_units'),
                            label: const Text('Single Units'),
                            selected: _soldAs == 'units',
                            onSelected: (val) {
                              if (!val) return;
                              setState(() {
                                _soldAs = 'units';
                                _quantityMode = 'units';
                                if (!_hasEditedPurchaseRate) {
                                  final uRate = widget.item.unitRate > 0
                                      ? widget.item.unitRate
                                      : widget.item.sheetRate;
                                  _ratePerSheetController.text = uRate > 0
                                      ? uRate.toStringAsFixed(2)
                                      : '';
                                }
                              });
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // 4. Units Per Sheet (required when soldAs == 'sheets')
                      if (_soldAs == 'sheets') ...[
                        Container(
                          key: _unitsPerSheetFieldKey,
                          child: TextFormField(
                            key: const Key('input_create_med_units_per_sheet'),
                            controller: _unitsPerSheetController,
                            focusNode: _unitsPerSheetFocusNode,
                            keyboardType: TextInputType.number,
                            decoration: _validatedQuantityDecoration(
                              labelText: 'Units Per Sheet *',
                              hasError: _hasUnitsPerSheetError,
                              prefixIcon: LucideIcons.hash,
                            ),
                            onChanged: (_) {
                              _onUnitsPerSheetChanged();
                              if (_hasAttemptedSubmit) {
                                setState(() {});
                              }
                            },
                            validator: (v) {
                              if (_soldAs == 'sheets') {
                                final p = int.tryParse((v ?? '').trim());
                                if (p == null || p <= 0) {
                                  return 'Enter units per sheet (> 0)';
                                }
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      // 5. Purchase Quantity & Quantity Type (§5.D.6)
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Container(
                              key: _quantityFieldKey,
                              child: TextFormField(
                                key: const Key('input_create_med_quantity'),
                                controller: _quantityController,
                                focusNode: _quantityFocusNode,
                                keyboardType: TextInputType.number,
                                decoration: _validatedQuantityDecoration(
                                  labelText: 'Purchase Quantity *',
                                  hasError: _hasQuantityError,
                                ),
                                onChanged: (_) {
                                  if (_hasAttemptedSubmit) {
                                    setState(() {});
                                  }
                                },
                                validator: (v) {
                                  final p = double.tryParse((v ?? '').trim());
                                  if (p == null || p <= 0) {
                                    return 'Enter valid quantity (> 0)';
                                  }
                                  return null;
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String>(
                              key: ValueKey('qty_mode_${_soldAs}_$_quantityMode'),
                              initialValue:
                                  _soldAs == 'units' ? 'units' : _quantityMode,
                              decoration: const InputDecoration(
                                labelText: 'Type',
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: 'sheets', child: Text('Sheets')),
                                DropdownMenuItem(
                                    value: 'units', child: Text('Units')),
                              ],
                              onChanged: _soldAs == 'units'
                                  ? null
                                  : (val) {
                                      if (val != null) {
                                        setState(() => _quantityMode = val);
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // 6. Purchase Rate (Per Sheet or Per Individual Unit)
                      TextFormField(
                        key: const Key('input_create_med_rate_per_sheet'),
                        controller: _ratePerSheetController,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: _soldAs == 'sheets'
                              ? 'Purchase Rate Per Sheet (₹) *'
                              : 'Purchase Rate Per Unit (₹) *',
                          hintText:
                              _soldAs == 'sheets' ? 'e.g. 85.00' : 'e.g. 25.00',
                          prefixText: '₹ ',
                        ),
                        onChanged: (_) => _hasEditedPurchaseRate = true,
                        validator: (v) {
                          final p = double.tryParse(v ?? '');
                          if (p == null || p < 0) {
                            return 'Enter valid purchase rate';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),

                      // 7. Selling Price (Per Sheet and Per Unit §5.D.8)
                      if (_soldAs == 'sheets')
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                key: const Key('input_create_med_sheet_selling'),
                                controller: _sellingPricePerSheetController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'Selling / Sheet (₹) *',
                                  hintText: '100.00',
                                  prefixText: '₹ ',
                                ),
                                onChanged: (_) => _syncSellingPriceFromSheet(),
                                validator: (v) {
                                  final p = double.tryParse(v ?? '');
                                  if (p == null || p < 0) return 'Invalid';
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                key: const Key('input_create_med_unit_selling'),
                                controller: _sellingPricePerUnitController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'Selling / Unit (₹) *',
                                  hintText: '10.00',
                                  prefixText: '₹ ',
                                ),
                                onChanged: (_) => _syncSellingPriceFromUnit(),
                                validator: (v) {
                                  final p = double.tryParse(v ?? '');
                                  if (p == null || p < 0) return 'Invalid';
                                  return null;
                                },
                              ),
                            ),
                          ],
                        )
                      else
                        TextFormField(
                          key: const Key('input_create_med_unit_selling_only'),
                          controller: _sellingPricePerUnitController,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Unit Selling Price (₹) *',
                            hintText: '25.00',
                            prefixText: '₹ ',
                          ),
                          validator: (v) {
                            final p = double.tryParse(v ?? '');
                            if (p == null || p < 0) return 'Invalid';
                            return null;
                          },
                        ),
                      const SizedBox(height: 12),

                      // 8. Minimum Stock & Placement / Rack Location
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: const Key('input_create_med_min_stock'),
                              controller: _minStockController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Min Stock Alert',
                                hintText: '10',
                                prefixIcon: Icon(LucideIcons.bell, size: 16),
                              ),
                              validator: (v) {
                                final val = double.tryParse((v ?? '').trim());
                                if (val == null || val < 0) return 'Invalid';
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              key: const Key('input_create_med_placement'),
                              controller: _placementController,
                              decoration: const InputDecoration(
                                labelText: 'Rack / Shelf (Opt.)',
                                hintText: 'e.g. Shelf A-2',
                                prefixIcon: Icon(LucideIcons.mapPin, size: 16),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // 9. HSN Code & GST Percentage (§5.D.9, §5.D.10)
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: const Key('input_create_med_hsn'),
                              controller: _hsnController,
                              decoration: const InputDecoration(
                                labelText: 'HSN Code (Optional)',
                                hintText: 'e.g. 3004 90 69',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              key: const Key('input_create_med_gst'),
                              controller: _gstController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'GST (%)',
                                hintText: '12',
                                suffixText: '%',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // 10. Medicine Discount (0% default, tap-to-replace §5.D.12, §10.C)
                      TextFormField(
                        key: const Key('input_create_med_discount'),
                        controller: _discountController,
                        focusNode: _discountFocusNode,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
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
                        validator: (v) {
                          if (v != null && v.trim().isNotEmpty) {
                            final p = double.tryParse(v.trim());
                            if (p == null || p < 0 || p > 100) {
                              return 'Enter 0 - 100%';
                            }
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),

                      // 11. Prescription Required (YES = H / H1, NO = General Med)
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
                                  Wrap(
                                    spacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'Prescription Required',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _isPrescriptionRequired
                                              ? AppColors.warning
                                                  .withValues(alpha: 0.14)
                                              : AppColors.primarySoft,
                                          borderRadius:
                                              BorderRadius.circular(AppRadii.sm),
                                        ),
                                        child: Text(
                                          _isPrescriptionRequired
                                              ? 'H / H1'
                                              : 'General Med',
                                          style: GoogleFonts.inter(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: _isPrescriptionRequired
                                                ? const Color(0xFFB45309)
                                                : AppColors.primaryDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'YES = Schedule H / H1 • NO = General Med',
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
                                  key: const Key('btn_create_med_rx_yes'),
                                  label: const Text('YES'),
                                  selected: _isPrescriptionRequired,
                                  onSelected: (val) {
                                    if (val) {
                                      setState(
                                        () => _isPrescriptionRequired = true,
                                      );
                                    }
                                  },
                                  selectedColor: AppColors.warning,
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  labelStyle: TextStyle(
                                    color: _isPrescriptionRequired
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ChoiceChip(
                                  key: const Key('btn_create_med_rx_no'),
                                  label: const Text('NO'),
                                  selected: !_isPrescriptionRequired,
                                  onSelected: (val) {
                                    if (val) {
                                      setState(
                                        () => _isPrescriptionRequired = false,
                                      );
                                    }
                                  },
                                  selectedColor: AppColors.primary,
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  labelStyle: TextStyle(
                                    color: !_isPrescriptionRequired
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Action Buttons
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(null),
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                              ),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: ElevatedButton(
                              key: const Key('btn_confirm_create_profile'),
                              onPressed: _isSubmitting ? null : _handleSave,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF059669),
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                              ),
                              child: _isSubmitting
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      'Create & Link Profile',
                                      style: GoogleFonts.outfit(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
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
            ),
          ],
        ),
      ),
    );
  }
}
