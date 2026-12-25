import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../models/receipt_extracted_item.dart';
import '../providers/app_providers.dart';

/// Persisted snapshot of an unfinished AI invoice extraction session so a
/// pharmacy owner never loses their spent monthly AI quota or in-progress
/// medicine matching / profile creation before confirming or discarding.
class PendingAiInvoiceSession {
  final String sessionId;
  final int supplierId;
  final String supplierName;
  final String sourceTitle;
  final String? invoiceNumber;
  final DateTime? invoiceDate;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<Map<String, dynamic>> serializedItems;
  final List<int> stagedMedicineIds;

  const PendingAiInvoiceSession({
    required this.sessionId,
    required this.supplierId,
    required this.supplierName,
    this.sourceTitle = 'AI Invoice Analysis',
    this.invoiceNumber,
    this.invoiceDate,
    required this.createdAt,
    required this.updatedAt,
    required this.serializedItems,
    this.stagedMedicineIds = const [],
  });

  int get activeItemCount =>
      serializedItems.where((m) => m['isIgnored'] != true).length;

  int get matchedCount => serializedItems
      .where((m) => m['isIgnored'] != true && m['matchedMedicineId'] != null)
      .length;

  int get pendingCount => (activeItemCount - matchedCount).clamp(0, activeItemCount);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sessionId': sessionId,
        'supplierId': supplierId,
        'supplierName': supplierName,
        'sourceTitle': sourceTitle,
        'invoiceNumber': invoiceNumber,
        'invoiceDate': invoiceDate?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'items': serializedItems,
        'stagedMedicineIds': stagedMedicineIds,
      };

  static PendingAiInvoiceSession? fromJson(Map<String, dynamic> json) {
    final sessionId = (json['sessionId']?.toString() ?? '').trim();
    final supplierId = (json['supplierId'] as num?)?.toInt();
    final supplierName = (json['supplierName']?.toString() ?? '').trim();
    if (sessionId.isEmpty || supplierId == null || supplierName.isEmpty) {
      return null;
    }

    final rawItems = (json['items'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final rawStaged = (json['stagedMedicineIds'] as List<dynamic>? ?? const [])
        .map((e) => (e as num?)?.toInt())
        .whereType<int>()
        .toList();

    final now = DateTime.now();
    return PendingAiInvoiceSession(
      sessionId: sessionId,
      supplierId: supplierId,
      supplierName: supplierName,
      sourceTitle:
          (json['sourceTitle']?.toString().trim().isNotEmpty == true)
              ? json['sourceTitle'].toString().trim()
              : 'AI Invoice Analysis',
      invoiceNumber: (json['invoiceNumber']?.toString().trim().isNotEmpty == true)
          ? json['invoiceNumber'].toString().trim()
          : null,
      invoiceDate: json['invoiceDate'] != null
          ? DateTime.tryParse(json['invoiceDate'].toString())
          : null,
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '') ?? now,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? now,
      serializedItems: rawItems,
      stagedMedicineIds: rawStaged,
    );
  }
}

class PendingAiInvoiceSessionStore {
  static const String _storageKey = 'pending_ai_invoice_sessions_v1';

  static Map<String, dynamic> serializeItem(ReceiptExtractedItem item) {
    return <String, dynamic>{
      'id': item.id,
      'rawLine': item.rawLine,
      'extractedName': item.extractedName,
      'strength': item.strength,
      'dosageForm': item.dosageForm,
      'sheets': item.sheets,
      'units': item.units,
      'totalUnits': item.totalUnits,
      'unitsPerSheet': item.unitsPerSheet,
      'batchNumber': item.batchNumber,
      'expiryDate': item.expiryDate?.toIso8601String(),
      'reminderMonths': item.reminderMonths,
      'unitRate': item.unitRate,
      'sheetRate': item.sheetRate,
      'mrp': item.mrp,
      'freeQuantity': item.freeQuantity,
      'packRaw': item.packRaw,
      'isIndividualUnit': item.isIndividualUnit,
      'hsnCode': item.hsnCode,
      'manufacturer': item.manufacturer,
      'gstPercentage': item.gstPercentage,
      'isPrescriptionRequired': item.isPrescriptionRequired,
      'matchedMedicineId': item.matchedMedicine?.id,
      'confidence': item.confidence.name,
      'confidenceScore': item.confidenceScore,
      'category': item.category.name,
      'statusMessage': item.statusMessage,
      'isBatchDetected': item.isBatchDetected,
      'isExistingBatch': item.isExistingBatch,
      'isIgnored': item.isIgnored,
    };
  }

  static Future<List<PendingAiInvoiceSession>> loadSessions(
    AppDatabase db,
  ) async {
    try {
      final raw = await db.getKeyValue(_storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final sessions = <PendingAiInvoiceSession>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          final parsed = PendingAiInvoiceSession.fromJson(entry);
          if (parsed != null && parsed.activeItemCount > 0) {
            sessions.add(parsed);
          }
        }
      }
      sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return sessions;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _writeSessions(
    AppDatabase db,
    List<PendingAiInvoiceSession> sessions,
  ) async {
    final encoded = jsonEncode(sessions.map((s) => s.toJson()).toList());
    await db.setKeyValue(_storageKey, encoded);
  }

  static Future<void> upsertSession(
    AppDatabase db,
    PendingAiInvoiceSession session,
  ) async {
    final existing = List<PendingAiInvoiceSession>.from(await loadSessions(db));
    final idx = existing.indexWhere((s) => s.sessionId == session.sessionId);
    if (idx >= 0) {
      existing[idx] = session;
    } else {
      existing.insert(0, session);
    }
    await _writeSessions(db, existing);
  }

  static Future<void> removeSession(AppDatabase db, String sessionId) async {
    final existing = List<PendingAiInvoiceSession>.from(await loadSessions(db));
    existing.removeWhere((s) => s.sessionId == sessionId);
    await _writeSessions(db, existing);
  }

  /// Discards a saved session and cleans up any 0-stock staged medicine
  /// profiles that were created during that unfinished session.
  static Future<void> discardSessionWithCleanup(
    AppDatabase db,
    PendingAiInvoiceSession session,
  ) async {
    for (final medId in session.stagedMedicineIds) {
      try {
        final m = await db.getMedicineById(medId);
        if (m != null && m.inventoryQuantity <= 0) {
          await db.deleteMedicine(medId);
        }
      } catch (_) {}
    }
    await removeSession(db, session.sessionId);
  }

  /// Reconstructs live [ReceiptExtractedItem] instances from a saved session,
  /// re-hydrating any matched or newly created [Medicine] rows from SQLite.
  static Future<List<ReceiptExtractedItem>> hydrateItems(
    AppDatabase db,
    PendingAiInvoiceSession session,
  ) async {
    final items = <ReceiptExtractedItem>[];
    for (final m in session.serializedItems) {
      final matchedId = (m['matchedMedicineId'] as num?)?.toInt();
      Medicine? matchedMed;
      if (matchedId != null) {
        final loaded = await db.getMedicineById(matchedId);
        if (loaded != null && !loaded.isDeleted) {
          matchedMed = loaded;
        }
      }

      final confName = m['confidence']?.toString() ?? 'low';
      final conf = MatchConfidence.values.firstWhere(
        (v) => v.name == confName,
        orElse: () => MatchConfidence.low,
      );

      final catName = m['category']?.toString() ?? 'needsReview';
      var cat = ScannedResultCategory.values.firstWhere(
        (v) => v.name == catName,
        orElse: () => ScannedResultCategory.needsReview,
      );

      // If a previously matched medicine was deleted before resuming, downgrade category
      if (matchedId != null && matchedMed == null) {
        cat = ScannedResultCategory.unrecognized;
      }

      final batchNum = m['batchNumber']?.toString();
      final hydratedItem = ReceiptExtractedItem(
        id: (m['id']?.toString() ?? 'ai_${items.length + 1}'),
        rawLine: m['rawLine']?.toString() ?? m['extractedName']?.toString() ?? '',
        extractedName: m['extractedName']?.toString() ?? '',
        strength: m['strength']?.toString(),
        dosageForm: m['dosageForm']?.toString(),
        sheets: (m['sheets'] as num?)?.toInt() ?? 0,
        units: (m['units'] as num?)?.toInt() ?? 0,
        totalUnits: (m['totalUnits'] as num?)?.toDouble(),
        unitsPerSheet: (m['unitsPerSheet'] as num?)?.toInt() ?? 0,
        batchNumber: batchNum,
        expiryDate: m['expiryDate'] != null
            ? DateTime.tryParse(m['expiryDate'].toString())
            : null,
        reminderMonths: (m['reminderMonths'] as num?)?.toInt() ?? 3,
        unitRate: (m['unitRate'] as num?)?.toDouble() ?? 0.0,
        sheetRate: (m['sheetRate'] as num?)?.toDouble() ?? 0.0,
        mrp: (m['mrp'] as num?)?.toDouble() ?? 0.0,
        freeQuantity: (m['freeQuantity'] as num?)?.toInt() ?? 0,
        packRaw: m['packRaw']?.toString(),
        isIndividualUnit: m['isIndividualUnit'] == true,
        hsnCode: m['hsnCode']?.toString(),
        manufacturer: m['manufacturer']?.toString(),
        gstPercentage: (m['gstPercentage'] as num?)?.toDouble(),
        isPrescriptionRequired: matchedMed != null
            ? matchedMed.isPrescriptionRequired
            : (m.containsKey('isPrescriptionRequired')
                ? m['isPrescriptionRequired'] == true
                : true),
        matchedMedicine: matchedMed,
        confidence: matchedMed == null && matchedId != null
            ? MatchConfidence.low
            : conf,
        confidenceScore: (m['confidenceScore'] as num?)?.toDouble() ?? 0.0,
        category: cat,
        statusMessage: m['statusMessage']?.toString() ?? '',
        isBatchDetected: m['isBatchDetected'] == true,
        isExistingBatch: m['isExistingBatch'] == true,
        isIgnored: m['isIgnored'] == true,
      );
      if (matchedMed != null) {
        if (matchedMed.soldAs == 'units') {
          hydratedItem.isIndividualUnit = true;
          hydratedItem.unitsPerSheet = 1;
          hydratedItem.sheetRate = 0.0;
          hydratedItem.totalUnits = hydratedItem.units.toDouble();
        } else if (matchedMed.unitsPerSheet > 0) {
          hydratedItem.isIndividualUnit = false;
          hydratedItem.unitsPerSheet = matchedMed.unitsPerSheet;
          if (hydratedItem.sheetRate > 0) {
            hydratedItem.unitRate =
                hydratedItem.sheetRate / matchedMed.unitsPerSheet;
          } else if (hydratedItem.unitRate > 0) {
            hydratedItem.sheetRate =
                hydratedItem.unitRate * matchedMed.unitsPerSheet;
          }
          hydratedItem.recalculate();
        }
      }
      items.add(hydratedItem);
    }
    return items;
  }
}

/// Reactive provider of all unfinished AI invoice extraction sessions.
final pendingAiSessionsProvider =
    FutureProvider<List<PendingAiInvoiceSession>>((ref) async {
      final db = ref.watch(databaseProvider);
      return PendingAiInvoiceSessionStore.loadSessions(db);
    });
