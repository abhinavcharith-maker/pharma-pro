import 'dart:math' as math;

import '../database/app_database.dart';
import '../models/receipt_extracted_item.dart';

/// Offline smart medicine normalization and matching engine (§11, §12, §14, §15, §16)
///
/// Matches extracted invoice items strictly against the store's actual operational
/// medicine profiles in the local database using MEDICINE NAME ONLY.
/// Brand names are preserved and distinct dosage/product variants are kept separate.
class SmartMedicineMatcher {
  final AppDatabase db;

  SmartMedicineMatcher(this.db);

  /// Matches all extracted items against actual operational medicine profiles in local DB.
  Future<List<ReceiptExtractedItem>> matchExtractedItems(
    List<ReceiptExtractedItem> items,
  ) async {
    if (items.isEmpty) return [];

    final allMedicines = await db.getAllMedicines();
    final operationalMedicines =
        allMedicines.where(AppDatabase.isOperationalMedicine).toList();
    final allBatches = await db.select(db.batches).get();

    for (final item in items) {
      _matchSingleItem(
        item: item,
        operationalMedicines: operationalMedicines,
        allBatches: allBatches,
      );

      final matched = item.matchedMedicine;
      final trimmedHsn = item.hsnCode?.trim();
      final hasHsn = trimmedHsn != null && trimmedHsn.isNotEmpty;
      final hasGst = item.gstPercentage != null;
      if (matched != null && (hasHsn || hasGst)) {
        await db.updateMedicineHsnAndGst(
          medicineId: matched.id,
          hsnCode: hasHsn ? trimmedHsn : null,
          gstPercentage: item.gstPercentage,
        );
        final refreshed = await db.getMedicineById(matched.id);
        if (refreshed != null) {
          item.matchedMedicine = refreshed;
          final idx =
              operationalMedicines.indexWhere((m) => m.id == refreshed.id);
          if (idx >= 0) {
            operationalMedicines[idx] = refreshed;
          }
        }
      }
    }

    return items;
  }

  void _matchSingleItem({
    required ReceiptExtractedItem item,
    required List<Medicine> operationalMedicines,
    required List<MedicineBatch> allBatches,
  }) {
    final normalizedRawName = _normalizeName(item.extractedName);

    // 1. Medicine identification uses ONLY medicine.name across actual
    // operational medicine profiles in the local database.
    Medicine? bestMedicine;
    double bestScore = 0.0;
    double secondBestScore = 0.0;

    for (final med in operationalMedicines) {
      final score = _calculateScore(
        extractedName: normalizedRawName,
        candidateName: _normalizeName(med.name),
      );

      if (score > bestScore) {
        secondBestScore = bestScore;
        bestScore = score;
        bestMedicine = med;
      } else if (score > secondBestScore) {
        secondBestScore = score;
      }
    }

    // Prevent ambiguous matches when two distinct medicines tie closely below exact match
    if (bestScore < 98.0 &&
        bestScore > 0 &&
        (bestScore - secondBestScore).abs() < 5.0 &&
        secondBestScore >= 55.0) {
      bestScore = 0.0;
      bestMedicine = null;
    }

    // 2. Determine Confidence Level
    item.confidenceScore = bestScore;
    item.matchedCatalogue = null;
    if (bestScore >= 80) {
      item.confidence = MatchConfidence.high;
      item.matchedMedicine = bestMedicine;
    } else if (bestScore >= 60) {
      item.confidence = MatchConfidence.medium;
      item.matchedMedicine = bestMedicine;
    } else {
      item.confidence = MatchConfidence.low;
      item.matchedMedicine = null;
    }

    // Sync unit configuration, prescription status & rates from matched operational profile.
    // Database profile always overrides any unitsPerSheet extracted from the slip.
    if (item.matchedMedicine != null) {
      final med = item.matchedMedicine!;
      item.isPrescriptionRequired = med.isPrescriptionRequired;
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
      } else if (med.unitsPerSheet > 0) {
        item.isIndividualUnit = false;
        item.unitsPerSheet = med.unitsPerSheet;
        if (item.sheetRate > 0) {
          item.unitRate = item.sheetRate / med.unitsPerSheet;
        } else if (item.unitRate > 0) {
          item.sheetRate = item.unitRate * med.unitsPerSheet;
        }
        item.recalculate();
      }
    }

    // 3. Check if batch number exists for matched medicine (Key: medicineId + batchNumber)
    item.isExistingBatch = false;
    if (item.matchedMedicine != null &&
        item.batchNumber != null &&
        item.batchNumber!.trim().isNotEmpty) {
      final bNum = item.batchNumber!.trim().toLowerCase();
      final hasBatch = allBatches.any(
        (b) =>
            b.medicineId == item.matchedMedicine!.id &&
            b.batchNumber.trim().toLowerCase() == bNum,
      );
      item.isExistingBatch = hasBatch;
    }

    // 4. Assign Category (§16)
    if (item.confidence == MatchConfidence.high ||
        item.confidence == MatchConfidence.medium) {
      if (item.batchNumber == null || item.batchNumber!.trim().isEmpty) {
        item.category = ScannedResultCategory.batchRequired;
        item.statusMessage = 'Batch number not detected — Required';
      } else if (item.isExistingBatch) {
        item.category = ScannedResultCategory.matchedWithBatch;
        item.statusMessage =
            'Existing medicine + existing batch (Stock will be added)';
      } else {
        item.category = ScannedResultCategory.matchedWithBatch;
        item.statusMessage = 'Existing medicine + new batch';
      }
    } else {
      item.category = ScannedResultCategory.unrecognized;
      item.statusMessage = 'Not found in operational medicine profiles';
    }

    // 5. Check if extraction quality is questionable -> NEEDS REVIEW
    if (item.totalUnits <= 0 ||
        item.extractedName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').length < 2) {
      item.category = ScannedResultCategory.needsReview;
      item.statusMessage = 'Extraction incomplete — Needs manual review';
    }
  }

  double _calculateScore({
    required String extractedName,
    required String candidateName,
  }) {
    if (extractedName.isEmpty || candidateName.isEmpty) return 0.0;

    // Exact normalized name match
    if (extractedName == candidateName) {
      return 100.0;
    }

    final extNumbers = _extractNumericTokens(extractedName);
    final candNumbers = _extractNumericTokens(candidateName);

    // Prevent incorrect matches between different numeric strengths/variants
    // e.g. "Dolo 650" must NEVER match "Dolo 500", "Pantop 40" != "Pantop 20".
    if (extNumbers.isNotEmpty && candNumbers.isNotEmpty) {
      if (!_setsEqual(extNumbers, candNumbers)) {
        return 0.0;
      }
    } else if (extNumbers.isNotEmpty != candNumbers.isNotEmpty) {
      // One specifies a dosage/number and the other does not -> do not auto-match
      return 0.0;
    }

    final extTokens = extractedName
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();
    final candTokens = candidateName
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();

    if (extTokens.isEmpty || candTokens.isEmpty) return 0.0;

    // Require the primary brand/word token to overlap so unrelated medicines never match
    final intersection = extTokens.intersection(candTokens);
    if (intersection.isEmpty) return 0.0;

    double score = 0.0;
    // Require a complete medicine name match across non-form tokens so distinct
    // variants/combinations never auto-match falsely.
    if (extTokens.length == candTokens.length &&
        intersection.length == extTokens.length) {
      score = 98.0;
    }

    return math.max(0.0, math.min(100.0, score));
  }

  Set<String> _extractNumericTokens(String normalized) {
    return RegExp(r'\b\d+(?:\.\d+)?\b')
        .allMatches(normalized)
        .map((m) => m.group(0)!)
        .toSet();
  }

  bool _setsEqual(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  String _normalizeName(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9.\s]'), ' ')
        .replaceAll(
          RegExp(
            r'\b(?:tab|tabs|tablet|tablets|cap|caps|capsule|capsules|syr|syrup|susp|suspension|inj|injection|drops?|oint|ointment|cream|gel|mg|ml|gm|mcg|iu)\b',
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
