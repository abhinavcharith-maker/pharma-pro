import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/theme/app_theme.dart';
import 'package:pharmacy_pro/core/utils/indian_date_formatter.dart';
import 'package:pharmacy_pro/core/widgets/reusable_widgets.dart';

/// Model for temporarily staged batches during unconfirmed workflows (e.g. New Purchase Order).
class StagedBatch {
  final String batchNumber;
  final DateTime expiryDate;
  final int reminderMonths;
  final double quantity;

  const StagedBatch({
    required this.batchNumber,
    required this.expiryDate,
    this.reminderMonths = 3,
    this.quantity = 0.0,
  });
}

/// Shows the reusable sliding batch assignment sheet for a specific medicine profile.
Future<void> showBatchAssignmentSheet({
  required BuildContext context,
  required Medicine medicine,
  VoidCallback? onBatchAdded,
  bool isStaged = false,
  List<StagedBatch>? initialStagedBatches,
  void Function(StagedBatch batch)? onAddStagedBatch,
  void Function(String batchNumber)? onDeleteStagedBatch,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 250),
      reverseDuration: Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    ),
    builder: (ctx) => BatchAssignmentSheet(
      medicine: medicine,
      onBatchAdded: onBatchAdded,
      isStaged: isStaged,
      initialStagedBatches: initialStagedBatches,
      onAddStagedBatch: onAddStagedBatch,
      onDeleteStagedBatch: onDeleteStagedBatch,
    ),
  );
}

/// Follow-up prompt sheet shown after a new medicine profile is successfully created.
Future<void> showPostSaveBatchPromptSheet({
  required BuildContext context,
  required Medicine medicine,
  required VoidCallback onAddBatchNumbers,
  required VoidCallback onSkip,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 250),
      reverseDuration: Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    ),
    builder: (ctx) => PostSaveBatchPromptSheet(
      medicine: medicine,
      onAddBatchNumbers: onAddBatchNumbers,
      onSkip: onSkip,
    ),
  );
}

class EditBatchDialogResult {
  final String batchNumber;
  final DateTime expiryDate;
  final double purchasePrice;
  final double quantity;
  final int reminderDays;

  const EditBatchDialogResult({
    required this.batchNumber,
    required this.expiryDate,
    required this.purchasePrice,
    required this.quantity,
    required this.reminderDays,
  });
}

/// Reusable dialog to edit batch details (batch number, expiry date, reminder
/// duration, purchasing cost per sheet & per unit, and quantity).
Future<EditBatchDialogResult?> showEditBatchDetailsDialog({
  required BuildContext context,
  required Medicine medicine,
  required MedicineBatch batch,
}) {
  return showDialog<EditBatchDialogResult>(
    context: context,
    builder: (_) => _EditBatchDetailsDialog(medicine: medicine, batch: batch),
  );
}

class _EditBatchDetailsDialog extends StatefulWidget {
  final Medicine medicine;
  final MedicineBatch batch;

  const _EditBatchDetailsDialog({required this.medicine, required this.batch});

  @override
  State<_EditBatchDetailsDialog> createState() =>
      _EditBatchDetailsDialogState();
}

class _EditBatchDetailsDialogState extends State<_EditBatchDetailsDialog> {
  late final bool isSheetsSupported;
  late final int ups;
  late final TextEditingController batchNumberController;
  late final TextEditingController costPerUnitController;
  late final TextEditingController costPerSheetController;
  late final TextEditingController expiryController;
  late final TextEditingController sheetsController;
  late final TextEditingController unitsController;

  bool isCostSyncing = false;
  late DateTime selectedExpiryDate;
  late int editReminderMonths;
  bool reminderChanged = false;
  String? batchNumberError;
  String? expiryDateError;
  String? costError;

  Medicine get medicine => widget.medicine;
  MedicineBatch get batch => widget.batch;

  @override
  void initState() {
    super.initState();
    isSheetsSupported = medicine.soldAs != 'units' && medicine.unitsPerSheet > 1;
    ups = isSheetsSupported ? medicine.unitsPerSheet : 1;

    final int initialSheets = isSheetsSupported ? (batch.quantity ~/ ups) : 0;
    final int initialUnits = isSheetsSupported
        ? (batch.quantity % ups).toInt()
        : batch.quantity.toInt();

    batchNumberController = TextEditingController(text: batch.batchNumber);
    final initialUnitCost = batch.purchasePrice;
    final initialSheetCost = initialUnitCost * ups;
    costPerUnitController = TextEditingController(
      text: initialUnitCost > 0
          ? (initialUnitCost.truncateToDouble() == initialUnitCost
                ? initialUnitCost.toStringAsFixed(0)
                : initialUnitCost.toStringAsFixed(2))
          : '',
    );
    costPerSheetController = TextEditingController(
      text: (isSheetsSupported && initialSheetCost > 0)
          ? (initialSheetCost.truncateToDouble() == initialSheetCost
                ? initialSheetCost.toStringAsFixed(0)
                : initialSheetCost.toStringAsFixed(2))
          : '',
    );
    expiryController = TextEditingController(
      text: IndianDateFormatter.formatMonthYear(batch.expiryDate),
    );
    selectedExpiryDate = batch.expiryDate;
    editReminderMonths = (batch.reminderDays / 30).round();
    if (!const [1, 2, 3, 6, 12].contains(editReminderMonths)) {
      editReminderMonths = 3;
    }

    sheetsController = TextEditingController(text: initialSheets.toString());
    unitsController = TextEditingController(text: initialUnits.toString());
  }

  @override
  void dispose() {
    batchNumberController.dispose();
    costPerUnitController.dispose();
    costPerSheetController.dispose();
    expiryController.dispose();
    sheetsController.dispose();
    unitsController.dispose();
    super.dispose();
  }

  void setDialogState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  Widget build(BuildContext ctx) {
    void syncFromSheet(String val) {
            if (isCostSyncing) return;
            final trimmed = val.trim();
            if (trimmed.isEmpty) {
              isCostSyncing = true;
              costPerUnitController.clear();
              isCostSyncing = false;
              if (costError != null) setDialogState(() => costError = null);
              return;
            }
            final sheetVal = double.tryParse(trimmed);
            if (sheetVal != null && sheetVal >= 0) {
              final unitVal = sheetVal / ups;
              isCostSyncing = true;
              costPerUnitController.text =
                  (unitVal.truncateToDouble() == unitVal
                      ? unitVal.toStringAsFixed(0)
                      : unitVal.toStringAsFixed(2));
              isCostSyncing = false;
              if (costError != null) setDialogState(() => costError = null);
            }
          }

          void syncFromUnit(String val) {
            if (isCostSyncing) return;
            final trimmed = val.trim();
            if (trimmed.isEmpty) {
              isCostSyncing = true;
              costPerSheetController.clear();
              isCostSyncing = false;
              if (costError != null) setDialogState(() => costError = null);
              return;
            }
            final unitVal = double.tryParse(trimmed);
            if (unitVal != null && unitVal >= 0) {
              if (isSheetsSupported) {
                final sheetVal = unitVal * ups;
                isCostSyncing = true;
                costPerSheetController.text =
                    (sheetVal.truncateToDouble() == sheetVal
                        ? sheetVal.toStringAsFixed(0)
                        : sheetVal.toStringAsFixed(2));
                isCostSyncing = false;
              }
              if (costError != null) setDialogState(() => costError = null);
            }
          }

          final curSheets = int.tryParse(sheetsController.text.trim()) ?? 0;
          final curUnits = int.tryParse(unitsController.text.trim()) ?? 0;
          final totalCalculatedUnits = isSheetsSupported
              ? (curSheets * ups) + curUnits
              : curUnits;

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            title: Row(
              children: [
                const Icon(
                  LucideIcons.edit3,
                  color: AppColors.primary,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Edit Batch Details',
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
                    'Batch Number *',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextFormField(
                    key: const Key('input_edit_batch_number'),
                    controller: batchNumberController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'e.g. BATCH-101',
                      errorText: batchNumberError,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                    ),
                    onChanged: (_) {
                      if (batchNumberError != null) {
                        setDialogState(() => batchNumberError = null);
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  ExpiryMonthYearInputField(
                    key: const Key('input_edit_batch_expiry_date'),
                    pickerKey: const Key('btn_edit_batch_pick_expiry'),
                    controller: expiryController,
                    initialDate: selectedExpiryDate,
                    errorText: expiryDateError,
                    labelText: 'Expiry Date (MM/YYYY) *',
                    onDateChanged: (picked) {
                      if (picked != null) {
                        setDialogState(() {
                          selectedExpiryDate = picked;
                          expiryDateError = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  Text(
                    'Expiry Reminder Alert *',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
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
                        onSelected: (s) {
                          if (s) {
                            setDialogState(() {
                              editReminderMonths = m;
                              reminderChanged = true;
                            });
                          }
                        },
                        selectedColor: AppColors.primary,
                        visualDensity: VisualDensity.compact,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),

                  if (isSheetsSupported) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Purchasing Cost / Sheet (₹)',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextFormField(
                                key: const Key(
                                  'input_edit_batch_purchase_price_sheet',
                                ),
                                controller: costPerSheetController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  prefixText: '₹ ',
                                  hintText: '0.00',
                                  errorText: costError,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                    horizontal: 12,
                                  ),
                                ),
                                onChanged: syncFromSheet,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Purchasing Cost / Unit (₹)',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextFormField(
                                key: const Key('input_edit_batch_purchase_price'),
                                controller: costPerUnitController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  prefixText: '₹ ',
                                  hintText: '0.00',
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 10,
                                    horizontal: 12,
                                  ),
                                ),
                                onChanged: syncFromUnit,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '1 Sheet = $ups Units. Entering either price automatically calculates the other.',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ] else ...[
                    Text(
                      'Purchasing Cost / Unit (₹)',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextFormField(
                      key: const Key('input_edit_batch_purchase_price'),
                      controller: costPerUnitController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixText: '₹ ',
                        hintText: '0.00',
                        errorText: costError,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ),
                      ),
                      onChanged: (_) {
                        if (costError != null) {
                          setDialogState(() => costError = null);
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 14),

                  Text(
                    'Adjust Quantity',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),

                  if (isSheetsSupported) ...[
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sheets (1 Sheet = $ups Units)',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(LucideIcons.minus, size: 16),
                              onPressed: curSheets > 0
                                  ? () {
                                      HapticFeedback.selectionClick();
                                      setDialogState(() {
                                        sheetsController.text =
                                            (curSheets - 1).toString();
                                      });
                                    }
                                  : null,
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                            Expanded(
                              child: TextFormField(
                                key: const Key('input_edit_batch_sheets'),
                                controller: sheetsController,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 8,
                                    horizontal: 4,
                                  ),
                                ),
                                onChanged: (_) => setDialogState(() {}),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(LucideIcons.plus, size: 16),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setDialogState(() {
                                  sheetsController.text =
                                      (curSheets + 1).toString();
                                });
                              },
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Single Units',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(LucideIcons.minus, size: 16),
                              onPressed: curUnits > 0
                                  ? () {
                                      HapticFeedback.selectionClick();
                                      setDialogState(() {
                                        unitsController.text =
                                            (curUnits - 1).toString();
                                      });
                                    }
                                  : null,
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                            Expanded(
                              child: TextFormField(
                                key: const Key('input_edit_batch_units'),
                                controller: unitsController,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 8,
                                    horizontal: 4,
                                  ),
                                ),
                                onChanged: (_) => setDialogState(() {}),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(LucideIcons.plus, size: 16),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setDialogState(() {
                                  unitsController.text =
                                      (curUnits + 1).toString();
                                });
                              },
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ] else ...[
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(LucideIcons.minus, size: 16),
                          onPressed: curUnits > 0
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setDialogState(() {
                                    unitsController.text =
                                        (curUnits - 1).toString();
                                  });
                                }
                              : null,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                        ),
                        Expanded(
                          child: TextFormField(
                            key: const Key('input_edit_batch_single_units'),
                            controller: unitsController,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: const InputDecoration(
                              isDense: true,
                              labelText: 'Units',
                              contentPadding: EdgeInsets.symmetric(
                                vertical: 8,
                                horizontal: 4,
                              ),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(LucideIcons.plus, size: 16),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setDialogState(() {
                              unitsController.text = (curUnits + 1).toString();
                            });
                          },
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'New Batch Quantity:',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          '$totalCalculatedUnits units',
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                key: const Key('btn_save_edit_batch_details'),
                onPressed: () {
                  final bNum = batchNumberController.text.trim();
                  if (bNum.isEmpty) {
                    setDialogState(
                      () => batchNumberError = 'Batch number cannot be empty',
                    );
                    return;
                  }

                  if (selectedExpiryDate.isBefore(DateTime.now())) {
                    setDialogState(
                      () => expiryDateError = 'Expiry date needs to be valid.',
                    );
                    return;
                  }

                  double cost = 0.0;
                  final costText = costPerUnitController.text.trim();
                  if (costText.isNotEmpty) {
                    final parsed = double.tryParse(costText);
                    if (parsed == null || parsed < 0) {
                      setDialogState(
                        () => costError = 'Enter a valid cost >= 0',
                      );
                      return;
                    }
                    cost = parsed;
                  }

                  if (totalCalculatedUnits < 0) return;

                  Navigator.pop(
                    ctx,
                    EditBatchDialogResult(
                      batchNumber: bNum.toUpperCase(),
                      expiryDate: selectedExpiryDate,
                      purchasePrice: cost,
                      quantity: totalCalculatedUnits.toDouble(),
                      reminderDays: reminderChanged
                          ? editReminderMonths * 30
                          : batch.reminderDays,
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Save Changes'),
              ),
            ],
          );
  }
}

class BatchAssignmentSheet extends ConsumerStatefulWidget {
  final Medicine medicine;
  final VoidCallback? onBatchAdded;
  final bool isStaged;
  final List<StagedBatch>? initialStagedBatches;
  final void Function(StagedBatch batch)? onAddStagedBatch;
  final void Function(String batchNumber)? onDeleteStagedBatch;

  const BatchAssignmentSheet({
    super.key,
    required this.medicine,
    this.onBatchAdded,
    this.isStaged = false,
    this.initialStagedBatches,
    this.onAddStagedBatch,
    this.onDeleteStagedBatch,
  });

  @override
  ConsumerState<BatchAssignmentSheet> createState() =>
      _BatchAssignmentSheetState();
}

class _BatchAssignmentSheetState extends ConsumerState<BatchAssignmentSheet> {
  final _batchNumberController = TextEditingController();
  final _batchNumberFocusNode = FocusNode();
  final _expiryController = TextEditingController();
  String? _batchNumberError;
  String? _expiryDateError;

  DateTime? _expiryDate;
  int _reminderMonths = 3;

  bool _isSaving = false;
  bool _isLoadingBatches = true;
  List<MedicineBatch> _assignedBatches = [];

  @override
  void initState() {
    super.initState();
    _loadBatches();
  }

  @override
  void dispose() {
    _batchNumberController.dispose();
    _batchNumberFocusNode.dispose();
    _expiryController.dispose();
    super.dispose();
  }

  Future<void> _loadBatches() async {
    try {
      List<MedicineBatch> dbBatches = [];
      if (widget.medicine.id > 0) {
        final db = ref.read(databaseProvider);
        dbBatches = await db.getBatchesForMedicine(widget.medicine.id);
      }

      final List<MedicineBatch> allBatches = List.from(dbBatches);
      if (widget.isStaged && widget.initialStagedBatches != null) {
        int tempId = -1;
        for (final s in widget.initialStagedBatches!) {
          if (!allBatches.any(
            (b) =>
                b.batchNumber.trim().toUpperCase() ==
                s.batchNumber.trim().toUpperCase(),
          )) {
            allBatches.add(
              MedicineBatch(
                id: tempId--,
                medicineId: widget.medicine.id,
                batchNumber: s.batchNumber,
                expiryDate: s.expiryDate,
                reminderDays: s.reminderMonths * 30,
                quantity: s.quantity,
                purchasePrice: 0.0,
                batchSource: 'staged',
                createdAt: DateTime.now(),
              ),
            );
          }
        }
      }

      if (mounted) {
        setState(() {
          _assignedBatches = allBatches;
          _isLoadingBatches = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingBatches = false);
      }
    }
  }

  Future<void> _handleAssignBatch() async {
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

    final normalized = batchNum.toUpperCase();
    bool isDuplicate = _assignedBatches.any(
      (b) => b.batchNumber.trim().toUpperCase() == normalized,
    );

    if (!isDuplicate && widget.medicine.id > 0) {
      final db = ref.read(databaseProvider);
      isDuplicate = await db.hasBatchNumberForMedicine(
        medicineId: widget.medicine.id,
        batchNumber: batchNum,
      );
    }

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
          duration: const Duration(seconds: 3),
        ),
      );
      _batchNumberFocusNode.requestFocus();
      return;
    }

    if (_expiryDate == null && _expiryController.text.trim().isNotEmpty) {
      _expiryDate = IndianDateFormatter.parseMonthYear(_expiryController.text.trim());
    }

    if (_expiryDate == null) {
      setState(() {
        _expiryDateError = 'Please select an expiry date (MM/YYYY).';
      });
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Please select an expiry date (MM/YYYY).',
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
      setState(() {
        _expiryDateError = 'Expiry date needs to be valid.';
      });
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

    if (widget.isStaged) {
      final staged = StagedBatch(
        batchNumber: batchNum,
        expiryDate: _expiryDate!,
        reminderMonths: _reminderMonths,
      );
      widget.onAddStagedBatch?.call(staged);

      final tempBatch = MedicineBatch(
        id: -DateTime.now().millisecondsSinceEpoch,
        medicineId: widget.medicine.id,
        batchNumber: batchNum,
        expiryDate: _expiryDate!,
        reminderDays: _reminderMonths * 30,
        quantity: 0.0,
        purchasePrice: 0.0,
        batchSource: 'staged',
        createdAt: DateTime.now(),
      );

      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _assignedBatches = [..._assignedBatches, tempBatch];
          _batchNumberController.clear();
          _expiryController.clear();
          _batchNumberError = null;
          _expiryDate = null;
        });
        _batchNumberFocusNode.unfocus();

        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Batch $batchNum assigned to ${widget.medicine.name}',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: AppColors.success,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      widget.onBatchAdded?.call();
      return;
    }

    setState(() => _isSaving = true);

    try {
      final db = ref.read(databaseProvider);
      await db.assignBatchToMedicine(
        medicineId: widget.medicine.id,
        batchNumber: batchNum,
        expiryDate: _expiryDate!,
        reminderDays: _reminderMonths * 30,
      );

      HapticFeedback.heavyImpact();

      // Invalidate stream providers to reflect across dashboard and inventory
      ref.invalidate(recentTenBatchesStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);

      final updated = await db.getBatchesForMedicine(widget.medicine.id);

      if (mounted) {
        setState(() {
          _assignedBatches = updated;
          _batchNumberController.clear();
          _expiryController.clear();
          _batchNumberError = null;
          _expiryDate = null;
          _isSaving = false;
        });
        _batchNumberFocusNode.unfocus();

        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Batch $batchNum assigned to ${widget.medicine.name}',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: AppColors.success,
            duration: const Duration(seconds: 2),
          ),
        );
      }

      widget.onBatchAdded?.call();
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
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _batchNumberError = e.toString().replaceAll('Exception: ', '');
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.toString().replaceAll('Exception: ', ''),
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _handleDeleteBatch(MedicineBatch batch) async {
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
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to delete batch "${batch.batchNumber}" for ${widget.medicine.name}?\n\nThis will remove the batch record from the inventory.',
          style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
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

    if (confirmed != true || !mounted) return;

    if (widget.isStaged && (batch.id <= 0 || batch.batchSource == 'staged')) {
      widget.onDeleteStagedBatch?.call(batch.batchNumber);
      setState(() {
        _assignedBatches.removeWhere(
          (b) =>
              b.batchNumber.trim().toUpperCase() ==
              batch.batchNumber.trim().toUpperCase(),
        );
      });
      widget.onBatchAdded?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Batch ${batch.batchNumber} removed',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    if (widget.isStaged && batch.id > 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cannot delete pre-existing committed batches from purchase draft.',
            ),
            backgroundColor: AppColors.warning,
          ),
        );
      }
      return;
    }

    final db = ref.read(databaseProvider);
    await db.deleteBatch(batch.id);

    ref.invalidate(recentTenBatchesStreamProvider);
    ref.invalidate(storageMedicinesStreamProvider);
    ref.invalidate(dashboardRecentMedicinesProvider);
    ref.invalidate(medicinesWithStockStreamProvider);
    ref.invalidate(activeMedicinesStreamProvider);
    ref.invalidate(sellMedicinesStreamProvider);

    await _loadBatches();
    widget.onBatchAdded?.call();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Batch ${batch.batchNumber} deleted',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _handleEditBatch(MedicineBatch batch) async {
    final result = await showEditBatchDetailsDialog(
      context: context,
      medicine: widget.medicine,
      batch: batch,
    );

    if (result == null || !mounted) return;

    if (widget.isStaged && (batch.id <= 0 || batch.batchSource == 'staged')) {
      setState(() {
        final idx = _assignedBatches.indexWhere(
          (b) =>
              b.batchNumber.trim().toUpperCase() ==
              batch.batchNumber.trim().toUpperCase(),
        );
        if (idx >= 0) {
          final old = _assignedBatches[idx];
          _assignedBatches[idx] = MedicineBatch(
            id: old.id,
            medicineId: old.medicineId,
            batchNumber: result.batchNumber,
            expiryDate: result.expiryDate,
            reminderDays: result.reminderDays,
            quantity: result.quantity,
            purchasePrice: result.purchasePrice,
            batchSource: old.batchSource,
            createdAt: old.createdAt,
          );
        }
      });
      widget.onBatchAdded?.call();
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
      return;
    }

    final db = ref.read(databaseProvider);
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

    await _loadBatches();
    widget.onBatchAdded?.call();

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
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    final effectiveBottomPadding = bottomInset > 0
        ? bottomInset + 16
        : math.max(navBottom, 16.0) + 16;
    final now = DateTime.now();

    return RepaintBoundary(
      child: Container(
        padding: EdgeInsets.only(
          top: 16,
          left: 20,
          right: 20,
          bottom: effectiveBottomPadding,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(24),
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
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
              const SizedBox(height: 12),

              // Sheet Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: const Icon(
                      LucideIcons.boxes,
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
                          'Assign Batches',
                          style: GoogleFonts.outfit(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.medicine.name,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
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
                    icon: const Icon(
                      LucideIcons.x,
                      size: 20,
                      color: AppColors.textMuted,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),

              // Scrollable content: Top Section + Assigned Batches
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.isStaged) ...[
                        // SECTION A: ADD A NEW BATCH
                        Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  LucideIcons.calendarPlus,
                                  size: 16,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'ADD A NEW BATCH',
                                  style: GoogleFonts.outfit(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Batch Number (autofocus: false to prevent opening keyboard automatically)
                            TextFormField(
                              key: const Key('input_batch_number'),
                              controller: _batchNumberController,
                              focusNode: _batchNumberFocusNode,
                              autofocus: false,
                              textCapitalization: TextCapitalization.characters,
                              decoration: InputDecoration(
                                labelText: 'Batch Number *',
                                hintText: 'e.g. BATCH-001',
                                prefixIcon: const Icon(
                                  LucideIcons.hash,
                                  size: 16,
                                ),
                                errorText: _batchNumberError,
                                isDense: true,
                              ),
                              onChanged: (_) {
                                if (_batchNumberError != null) {
                                  setState(() => _batchNumberError = null);
                                }
                              },
                            ),
                            const SizedBox(height: 12),

                            // Expiry Date Selection (Month + Year Only §14)
                            ExpiryMonthYearInputField(
                              key: const Key('input_batch_expiry_date'),
                              pickerKey: const Key('btn_select_expiry_date'),
                              controller: _expiryController,
                              initialDate: _expiryDate,
                              errorText: _expiryDateError,
                              labelText: 'Expiry Date (MM/YYYY) *',
                              onDateChanged: (picked) {
                                setState(() {
                                  _expiryDate = picked;
                                  _expiryDateError = null;
                                });
                              },
                            ),
                            const SizedBox(height: 12),

                            // Expiry Reminder Chips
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
                                  onSelected: (s) => s
                                      ? setState(() => _reminderMonths = m)
                                      : null,
                                  selectedColor: AppColors.primary,
                                  visualDensity: VisualDensity.compact,
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 14),

                            // Submit Button
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                key: const Key('btn_add_batch'),
                                onPressed: _isSaving
                                    ? null
                                    : _handleAssignBatch,
                                icon: _isSaving
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(LucideIcons.check, size: 16),
                                label: Text(
                                  _isSaving ? 'Assigning...' : 'ADD BATCH',
                                  style: GoogleFonts.outfit(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.md,
                                    ),
                                  ),
                                  elevation: 0,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ] else ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.shieldCheck,
                                size: 20,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Batches are strictly registered during Stock Entry via Add Quantity. Below are all active batches assigned to this profile.',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.primaryDark,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // SECTION B: ASSIGNED BATCHES
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'ASSIGNED BATCHES',
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                              letterSpacing: 0.3,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(
                                AppRadii.full,
                              ),
                            ),
                            child: Text(
                              '${_assignedBatches.length}',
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
                      else if (_assignedBatches.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 20,
                          ),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text(
                            'No batches assigned to ${widget.medicine.name} yet.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: AppColors.textMuted,
                            ),
                          ),
                        )
                      else
                        ..._assignedBatches.map((batch) {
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
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: isExpired
                                          ? AppColors.expiredBg
                                          : (isExpiringSoon
                                                ? AppColors.expiringSoonBg
                                                : AppColors.primarySoft),
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.sm,
                                      ),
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
                                      size: 16,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'Batch #${batch.batchNumber}',
                                                style: GoogleFonts.outfit(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 14,
                                                  color: AppColors.textPrimary,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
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
                                                      BorderRadius.circular(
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
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 1,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      AppColors.expiringSoonBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppRadii.sm,
                                                      ),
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
                                          'Exp: ${IndianDateFormatter.formatMonthYear(batch.expiryDate)} • ${reminderMonths > 0 ? "$reminderMonths mos alert" : "${batch.reminderDays}d alert"}\nStock: ${batch.quantity.toInt()} units • Cost: ₹${batch.purchasePrice.toStringAsFixed(2)}',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                            height: 1.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    key: ValueKey('btn_edit_batch_${batch.id}'),
                                    icon: const Icon(
                                      LucideIcons.edit2,
                                      size: 16,
                                      color: AppColors.primaryDark,
                                    ),
                                    onPressed: () => _handleEditBatch(batch),
                                    tooltip: 'Edit Batch Details',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 32,
                                      minHeight: 32,
                                    ),
                                  ),
                                  IconButton(
                                    key: ValueKey('btn_delete_batch_${batch.id}'),
                                    icon: const Icon(
                                      LucideIcons.trash2,
                                      size: 16,
                                      color: AppColors.textMuted,
                                    ),
                                    onPressed: () => _handleDeleteBatch(batch),
                                    tooltip: 'Delete Batch',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 32,
                                      minHeight: 32,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(height: 12),
                    ],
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

/// Follow-up prompt sheet shown after saving a new medicine profile.
class PostSaveBatchPromptSheet extends StatelessWidget {
  final Medicine medicine;
  final VoidCallback onAddBatchNumbers;
  final VoidCallback onSkip;

  const PostSaveBatchPromptSheet({
    super.key,
    required this.medicine,
    required this.onAddBatchNumbers,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final navBottom = MediaQuery.viewPaddingOf(context).bottom;
    final effectiveBottomPadding = bottomInset > 0
        ? bottomInset + 16
        : math.max(navBottom, 16.0) + 16;

    return RepaintBoundary(
      child: Container(
        padding: EdgeInsets.only(
          top: 16,
          left: 20,
          right: 20,
          bottom: effectiveBottomPadding,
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: const Icon(
                    LucideIcons.checkCircle2,
                    color: AppColors.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Medicine Profile Created',
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        medicine.name,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Would you like to assign batch numbers and expiry dates to this medicine now?',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                color: AppColors.textPrimary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              key: const Key('btn_post_save_add_batch'),
              onPressed: onAddBatchNumbers,
              icon: const Icon(LucideIcons.boxes, size: 16),
              label: const Text('ADD BATCH NUMBERS'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                elevation: 0,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('btn_post_save_skip'),
              onPressed: onSkip,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                side: const BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: const Text('SKIP'),
            ),
          ],
        ),
      ),
    );
  }
}
