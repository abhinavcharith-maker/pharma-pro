import 'dart:math' as math;

import '../data/medicine_catalogue.dart';
import '../database/app_database.dart';

enum MatchConfidence { high, medium, low }

enum ScannedResultCategory {
  matched, // Category 1 — Matched Medicines
  matchedWithBatch, // Category 2 — Matched Medicines with Batch
  batchRequired, // Category 3 — Batch Required (missing/unclear batch)
  unrecognized, // Category 4 — Unrecognized / New Medicines
  needsReview, // Category 5 — Needs Review (questionable OCR or conflicting data)
}

/// Represents an item extracted from a supplier invoice or receipt document (§9, §10, §16)
class ReceiptExtractedItem {
  final String id;
  String rawLine;
  String extractedName;
  String? strength;
  String? dosageForm;
  int sheets;
  int units;
  double totalUnits;
  int unitsPerSheet;
  String? batchNumber;
  DateTime? expiryDate;
  int reminderMonths;
  double unitRate;
  double sheetRate;
  double mrp;
  int freeQuantity;
  String? packRaw;
  bool isIndividualUnit;
  String? hsnCode;
  String? manufacturer;
  double? gstPercentage;
  bool isPrescriptionRequired;

  String? get companyName => manufacturer;
  set companyName(String? val) => manufacturer = val;

  // Matching metadata
  Medicine? matchedMedicine;
  CatalogueMedicine? matchedCatalogue;
  MatchConfidence confidence;
  double confidenceScore;
  ScannedResultCategory category;
  String statusMessage;
  bool isBatchDetected;
  bool isExistingBatch;
  bool isIgnored;

  ReceiptExtractedItem({
    required this.id,
    required this.rawLine,
    required this.extractedName,
    this.strength,
    this.dosageForm,
    this.sheets = 0,
    this.units = 0,
    double? totalUnits,
    this.unitsPerSheet = 0,
    this.batchNumber,
    this.expiryDate,
    this.reminderMonths = 3,
    this.unitRate = 0.0,
    this.sheetRate = 0.0,
    this.mrp = 0.0,
    this.freeQuantity = 0,
    this.packRaw,
    this.isIndividualUnit = false,
    this.hsnCode,
    this.manufacturer,
    this.gstPercentage,
    this.isPrescriptionRequired = true,
    this.matchedMedicine,
    this.matchedCatalogue,
    this.confidence = MatchConfidence.low,
    this.confidenceScore = 0.0,
    this.category = ScannedResultCategory.needsReview,
    this.statusMessage = '',
    this.isBatchDetected = false,
    this.isExistingBatch = false,
    this.isIgnored = false,
  }) : totalUnits = totalUnits ??
            ((sheets * (unitsPerSheet > 0 ? unitsPerSheet : 1) + units)
                .toDouble());

  /// Billable line total excluding free bonus quantity so stock includes free
  /// items while the payable purchase bill only charges paid quantity.
  double get billableLineTotal {
    if (sheets > 0) {
      final paidSheets =
          freeQuantity > 0 ? math.max(0, sheets - freeQuantity) : sheets;
      if (sheetRate > 0) {
        return paidSheets * sheetRate + units * unitRate;
      }
      final ups = unitsPerSheet > 0 ? unitsPerSheet : 1;
      return (paidSheets * ups + units) * unitRate;
    }
    final paidUnits =
        freeQuantity > 0 ? math.max(0, units - freeQuantity) : units;
    return paidUnits * unitRate;
  }

  /// Recalculate derived units and sheet rate
  void recalculate() {
    final ups = unitsPerSheet > 0 ? unitsPerSheet : 1;
    if (sheets > 0) {
      totalUnits = (sheets * ups + units).toDouble();
    } else {
      totalUnits = units.toDouble();
    }
    if (unitRate > 0 && sheetRate == 0 && unitsPerSheet > 0) {
      sheetRate = unitRate * unitsPerSheet;
    } else if (sheetRate > 0 && unitRate == 0 && unitsPerSheet > 0) {
      unitRate = sheetRate / unitsPerSheet;
    }
  }

  ReceiptExtractedItem copyWith({
    String? id,
    String? rawLine,
    String? extractedName,
    String? strength,
    String? dosageForm,
    int? sheets,
    int? units,
    double? totalUnits,
    int? unitsPerSheet,
    String? batchNumber,
    DateTime? expiryDate,
    int? reminderMonths,
    double? unitRate,
    double? sheetRate,
    double? mrp,
    int? freeQuantity,
    String? packRaw,
    bool? isIndividualUnit,
    String? hsnCode,
    String? manufacturer,
    double? gstPercentage,
    bool? isPrescriptionRequired,
    Medicine? matchedMedicine,
    CatalogueMedicine? matchedCatalogue,
    MatchConfidence? confidence,
    double? confidenceScore,
    ScannedResultCategory? category,
    String? statusMessage,
    bool? isBatchDetected,
    bool? isExistingBatch,
    bool? isIgnored,
  }) {
    return ReceiptExtractedItem(
      id: id ?? this.id,
      rawLine: rawLine ?? this.rawLine,
      extractedName: extractedName ?? this.extractedName,
      strength: strength ?? this.strength,
      dosageForm: dosageForm ?? this.dosageForm,
      sheets: sheets ?? this.sheets,
      units: units ?? this.units,
      totalUnits: totalUnits ?? this.totalUnits,
      unitsPerSheet: unitsPerSheet ?? this.unitsPerSheet,
      batchNumber: batchNumber ?? this.batchNumber,
      expiryDate: expiryDate ?? this.expiryDate,
      reminderMonths: reminderMonths ?? this.reminderMonths,
      unitRate: unitRate ?? this.unitRate,
      sheetRate: sheetRate ?? this.sheetRate,
      mrp: mrp ?? this.mrp,
      freeQuantity: freeQuantity ?? this.freeQuantity,
      packRaw: packRaw ?? this.packRaw,
      isIndividualUnit: isIndividualUnit ?? this.isIndividualUnit,
      hsnCode: hsnCode ?? this.hsnCode,
      manufacturer: manufacturer ?? this.manufacturer,
      gstPercentage: gstPercentage ?? this.gstPercentage,
      isPrescriptionRequired:
          isPrescriptionRequired ?? this.isPrescriptionRequired,
      matchedMedicine: matchedMedicine ?? this.matchedMedicine,
      matchedCatalogue: matchedCatalogue ?? this.matchedCatalogue,
      confidence: confidence ?? this.confidence,
      confidenceScore: confidenceScore ?? this.confidenceScore,
      category: category ?? this.category,
      statusMessage: statusMessage ?? this.statusMessage,
      isBatchDetected: isBatchDetected ?? this.isBatchDetected,
      isExistingBatch: isExistingBatch ?? this.isExistingBatch,
      isIgnored: isIgnored ?? this.isIgnored,
    );
  }
}
