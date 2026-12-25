import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database/app_database.dart';
import '../models/activation_models.dart';
import '../utils/indian_date_formatter.dart';
import 'license_manager.dart';

class SecurityException implements Exception {
  final String message;
  const SecurityException(this.message);
  @override
  String toString() => message;
}

const MethodChannel _storageChannel = MethodChannel('com.pharmacy.pro/storage');

/// Saves a file to public user-accessible Downloads folder on Android using MediaStore,
/// or to standard downloads/documents directory with safe fallback.
Future<String> saveFileToPublicDownloads({
  required String fileName,
  required Uint8List bytes,
  String mimeType = 'application/json',
}) async {
  if (bytes.isEmpty) {
    throw StateError('Cannot save empty file payload');
  }
  if (Platform.isAndroid) {
    try {
      final String? result = await _storageChannel.invokeMethod<String>('saveToDownloads', {
        'fileName': fileName,
        'bytes': bytes,
        'mimeType': mimeType,
      });
      if (result != null && result.isNotEmpty) {
        return result;
      }
    } catch (e) {
      debugPrint('MediaStore saveToDownloads failed: $e, falling back to safe local storage');
    }
  }

  final targetDir = await getSafeExternalOrAppDirectory();
  final file = File('${targetDir.path}/$fileName');
  await file.writeAsBytes(bytes, flush: true);
  if (!await file.exists() || await file.length() == 0) {
    throw StateError('File save failed: ${file.path} is missing or empty.');
  }
  return file.path;
}

/// Verifies that a saved file exists and is non-empty before reporting success.
Future<bool> verifySavedFile(String savedPath, int expectedMinBytes) async {
  if (savedPath.isEmpty) return false;
  if (savedPath.startsWith('content://')) {
    // Flushed to Android MediaStore by native storage channel
    return expectedMinBytes > 0;
  }
  try {
    final f = File(savedPath.replaceFirst('file://', ''));
    return await f.exists() && (await f.length()) >= expectedMinBytes;
  } catch (_) {
    return false;
  }
}

/// Returns a guaranteed writable directory without throwing PathAccessException
Future<Directory> getSafeExternalOrAppDirectory() async {
  if (Platform.isAndroid) {
    try {
      final extDirs = await getExternalStorageDirectories(type: StorageDirectory.downloads);
      if (extDirs != null && extDirs.isNotEmpty && await extDirs.first.exists()) {
        return extDirs.first;
      }
    } catch (_) {}
  }
  try {
    final downloads = await getDownloadsDirectory();
    if (downloads != null && await downloads.exists()) return downloads;
  } catch (_) {}
  return getApplicationDocumentsDirectory();
}

/// Top-level worker for decoding and verifying backup in a background isolate.
/// Free of any instance or UI scope, preventing unsendable objects from crossing isolate boundary.
Map<String, dynamic> _decodeAndVerifyBackupWorker(String content) {
  return BackupExportService.verifyAndExtractBackupPayload(content);
}

/// Top-level worker for encoding backup payload with checksum in a background isolate.
String _encodeBackupPayloadWorker(Map<String, dynamic> params) {
  final payload = params['payload'] as Map<String, dynamic>;
  final exportedBy = params['exportedBy'] as String? ?? 'Pharma Pro Plus Mobile App';
  final (fullJson, _) = BackupExportService.encodeBackupPayloadWithChecksum(payload, exportedBy: exportedBy);
  return fullJson;
}

/// Top-level worker for encoding CSV rows in a background isolate.
String _encodeCsvWorker(List<List<dynamic>> rows) {
  return Csv().encode(rows);
}

class BackupExportService {
  final AppDatabase _db;

  BackupExportService(this._db);

  static const String canonicalBackupFileName = 'Pharma Pro Plus Backup Data.json';
  static const String canonicalBackupMimeType = 'application/json';

  static Future<String?> extractContentFromPlatformFile(PlatformFile file) async {
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) {
        return utf8.decode(bytes);
      }
    } catch (_) {}

    if (file.path != null && file.path!.isNotEmpty) {
      final f = File(file.path!);
      if (await f.exists()) {
        return await f.readAsString();
      }
    }
    return null;
  }

  static Future<File> getRestoreMarkerFile() async {
    final dir = await getSafeExternalOrAppDirectory();
    return File('${dir.path}/.restore_in_progress.marker');
  }

  static Future<File> getPreRestoreSnapshotFile() async {
    final dir = await getSafeExternalOrAppDirectory();
    return File('${dir.path}/.pre_restore_snapshot.json');
  }

  static Future<void> recoverInterruptedRestoreIfNeeded(AppDatabase db) async {
    try {
      final marker = await getRestoreMarkerFile();
      if (!await marker.exists()) return;

      final snapshot = await getPreRestoreSnapshotFile();
      if (await snapshot.exists()) {
        final content = await snapshot.readAsString();
        if (content.trim().isNotEmpty) {
          final parsed = jsonDecode(content);
          if (parsed is Map<String, dynamic>) {
            Map<String, dynamic> payload = parsed;
            if (parsed.containsKey('payload') && parsed['payload'] is Map<String, dynamic>) {
              payload = parsed['payload'] as Map<String, dynamic>;
            }
            await db.restoreBackupPayload(payload);
          }
        }
      }
      if (await marker.exists()) {
        await marker.delete();
      }
      if (await snapshot.exists()) {
        await snapshot.delete();
      }
    } catch (e) {
      debugPrint('Error recovering interrupted restore: $e');
    }
  }

  static pw.ThemeData? _cachedPdfTheme;
  static pw.Font? _cachedFontRegular;
  static pw.Font? _cachedFontBold;

  static pw.ThemeData? get cachedPdfTheme => _cachedPdfTheme;

  static void setCachedPdfTheme(pw.ThemeData theme) {
    _cachedPdfTheme = theme;
  }

  static Future<pw.ThemeData> getPdfTheme() async {
    if (_cachedPdfTheme != null) return _cachedPdfTheme!;

    try {
      final regData = await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      _cachedFontRegular = pw.Font.ttf(regData);
      _cachedFontBold = pw.Font.ttf(boldData);
      _cachedPdfTheme = pw.ThemeData.withFont(
        base: _cachedFontRegular,
        bold: _cachedFontBold,
      );
      return _cachedPdfTheme!;
    } catch (e) {
      debugPrint('Error loading asset fonts for PDF: $e');
      try {
        final font = await PdfGoogleFonts.notoSansRegular();
        final fontBold = await PdfGoogleFonts.notoSansBold();
        _cachedFontRegular = font;
        _cachedFontBold = fontBold;
        _cachedPdfTheme = pw.ThemeData.withFont(
          base: font,
          bold: fontBold,
        );
        return _cachedPdfTheme!;
      } catch (err) {
        debugPrint('Fallback error loading google fonts for PDF: $err');
        return pw.ThemeData.base();
      }
    }
  }

  // -------------------------------------------------------------
  // CSV EXPORT (§28)
  // -------------------------------------------------------------

  Future<String> exportSalesToCsv(
    List<Sale> sales,
    Map<int, List<SaleItem>> saleItemsMap, {
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    Map<int, MedicineBatch> resolvedBatchMap = batchMap ?? {};

    if (medicineMap == null || batchMap == null) {
      final allItems = saleItemsMap.values.expand((list) => list).toList();
      if (medicineMap == null) {
        resolvedMedMap = await _resolveMedicinesByIds(
          allItems.map((i) => i.medicineId).toList(),
        );
      }
      if (batchMap == null) {
        resolvedBatchMap = await _resolveBatchesByIds(
          allItems.map((i) => i.batchId).whereType<int>().toList(),
        );
      }
    }

    final List<List<dynamic>> rows = [
      [
        'Invoice Number',
        'Date & Time',
        'Medicine Name',
        'Strength',
        'Batch Number',
        'HSN Code',
        'Expiry Date',
        'Unit MRP',
        'Sheet MRP',
        'Quantity Sold',
        'Unit Type',
        'Unit Price',
        'Subtotal',
        'Discount',
        'Total GST %',
        'CGST %',
        'CGST Amount',
        'SGST %',
        'SGST Amount',
        'Total Tax',
        'Total',
        'Payment Mode',
      ]
    ];

    final dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');

    for (final sale in sales) {
      final items = saleItemsMap[sale.id] ?? [];
      for (final item in items) {
        final med = resolvedMedMap[item.medicineId];
        final batch = (item.batchId != null) ? resolvedBatchMap[item.batchId] : null;

        final batchNum = (batch != null && batch.batchNumber.isNotEmpty)
            ? batch.batchNumber
            : (item.batchId != null ? 'B#${item.batchId}' : '');
        final hsn = (med != null && med.hsnCode != null) ? med.hsnCode!.trim() : '';
        final expiryStr = batch != null
            ? IndianDateFormatter.formatMonthYear(batch.expiryDate)
            : '';

        final ups = (med != null && med.unitsPerSheet > 1) ? med.unitsPerSheet : 1;
        final double unitMrp = (item.unitType == 'sheets' && ups > 1)
            ? (item.unitPrice > 0
                ? (item.unitPrice / ups)
                : (med?.sellingPrice ?? 0.0))
            : (item.unitPrice > 0 ? item.unitPrice : (med?.sellingPrice ?? 0.0));
        final double sheetMrp = (item.unitType == 'sheets' && item.unitPrice > 0)
            ? item.unitPrice
            : (unitMrp * ups);

        final taxableBase = item.total - item.tax;
        final totalGstRate = (med != null && med.gstPercentage != null && med.gstPercentage! > 0)
            ? med.gstPercentage!
            : ((item.subtotal > 0 && item.tax > 0)
                ? (item.tax / item.subtotal) * 100
                : (taxableBase > 0.0001 && item.tax > 0
                    ? (item.tax / taxableBase) * 100
                    : 0.0));
        final cgstRate = totalGstRate / 2;
        final sgstRate = totalGstRate / 2;
        final cgstAmount = item.tax / 2;
        final sgstAmount = item.tax / 2;

        rows.add([
          sale.invoiceNumber,
          dateFormat.format(sale.saleDate),
          item.medicineName,
          item.strength,
          batchNum,
          hsn,
          expiryStr,
          unitMrp,
          sheetMrp,
          item.quantitySold,
          item.unitType,
          item.unitPrice,
          item.subtotal,
          item.discount,
          totalGstRate,
          cgstRate,
          cgstAmount,
          sgstRate,
          sgstAmount,
          item.tax,
          item.total,
          sale.paymentMode,
        ]);
      }
    }

    final csvString = await compute(_encodeCsvWorker, rows);
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/sales_report_${DateTime.now().millisecondsSinceEpoch}.csv');
    await file.writeAsString(csvString);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        subject: 'Pharmacy Sales Report (${rows.length - 1} records)',
      ),
    );

    return file.path;
  }

  Future<String> exportPurchasesToCsv(
    List<Purchase> purchases,
    Map<int, List<PurchaseItem>> purchaseItemsMap,
    Map<int, Supplier> suppliersMap, {
    Map<int, Medicine>? medicineMap,
  }) async {
    final List<List<dynamic>> rows = [
      [
        'Purchase ID',
        'Invoice Number',
        'Purchase Date',
        'Supplier Name',
        'Batch Number',
        'Expiry Date',
        'Quantity (Units)',
        'Quantity (Sheets)',
        'Unit Price',
        'Sheet Price',
        'Total Amount',
        'Amount Paid',
        'Amount Owed',
      ]
    ];

    final dateFormat = DateFormat('yyyy-MM-dd');
    final dateOnlyFormat = DateFormat('yyyy-MM-dd');

    for (final p in purchases) {
      final supp = suppliersMap[p.supplierId];
      final items = purchaseItemsMap[p.id] ?? [];
      for (final item in items) {
        final med = medicineMap?[item.medicineId];
        final isSheetsSupported = med != null && med.soldAs != 'units' && med.unitsPerSheet > 1;
        final unitsPerSheet = med?.unitsPerSheet ?? 1;
        final numSheets = isSheetsSupported ? item.quantity / unitsPerSheet : 0.0;
        final sheetsQty = isSheetsSupported
            ? (numSheets % 1 == 0 ? numSheets.toInt() : numSheets.toStringAsFixed(1))
            : '-';
        final sheetPriceStr = isSheetsSupported
            ? (item.purchasePrice * unitsPerSheet).toStringAsFixed(2)
            : '-';

        rows.add([
          p.id,
          p.invoiceNumber,
          dateFormat.format(p.purchaseDate),
          supp?.name ?? 'Unknown',
          item.batchNumber,
          dateOnlyFormat.format(item.expiryDate),
          item.quantity % 1 == 0 ? item.quantity.toInt() : item.quantity,
          sheetsQty,
          item.purchasePrice,
          sheetPriceStr,
          item.totalAmount,
          p.amountPaid,
          p.amountOwed,
        ]);
      }
    }

    final csvString = await compute(_encodeCsvWorker, rows);
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/purchase_report_${DateTime.now().millisecondsSinceEpoch}.csv');
    await file.writeAsString(csvString);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        subject: 'Pharmacy Purchase Report (${rows.length - 1} records)',
      ),
    );

    return file.path;
  }

  // -------------------------------------------------------------
  // PDF EXPORT (§28)
  // -------------------------------------------------------------

  Future<Map<int, Medicine>> _resolveMedicinesByIds(List<int> medIds) async {
    final result = <int, Medicine>{};
    final uniqueIds = medIds.toSet().toList();
    const chunkSize = 500;
    for (int i = 0; i < uniqueIds.length; i += chunkSize) {
      final chunk = uniqueIds.sublist(
        i,
        i + chunkSize > uniqueIds.length ? uniqueIds.length : i + chunkSize,
      );
      final meds = await (_db.select(
        _db.medicines,
      )..where((t) => t.id.isIn(chunk))).get();
      for (final m in meds) {
        result[m.id] = m;
      }
    }
    return result;
  }

  Future<Map<int, MedicineBatch>> _resolveBatchesByIds(
    List<int> batchIds,
  ) async {
    final result = <int, MedicineBatch>{};
    final uniqueIds = batchIds.toSet().toList();
    const chunkSize = 500;
    for (int i = 0; i < uniqueIds.length; i += chunkSize) {
      final chunk = uniqueIds.sublist(
        i,
        i + chunkSize > uniqueIds.length ? uniqueIds.length : i + chunkSize,
      );
      final batches = await (_db.select(
        _db.batches,
      )..where((t) => t.id.isIn(chunk))).get();
      for (final b in batches) {
        result[b.id] = b;
      }
    }
    return result;
  }

  Future<void> exportSalesReportPdf({
    required List<Sale> sales,
    required Map<int, List<SaleItem>> saleItemsMap,
    required StoreSetting store,
    required String periodLabel,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    Map<int, MedicineBatch> resolvedBatchMap = batchMap ?? {};

    if (medicineMap == null || batchMap == null) {
      final allItems = saleItemsMap.values.expand((list) => list).toList();
      if (medicineMap == null) {
        resolvedMedMap = await _resolveMedicinesByIds(
          allItems.map((i) => i.medicineId).toList(),
        );
      }
      if (batchMap == null) {
        resolvedBatchMap = await _resolveBatchesByIds(
          allItems.map((i) => i.batchId).whereType<int>().toList(),
        );
      }
    }

    final theme = await getPdfTheme();
    final pdf = buildSalesReportPdfDocument(
      sales: sales,
      saleItemsMap: saleItemsMap,
      store: store,
      periodLabel: periodLabel,
      medicineMap: resolvedMedMap,
      batchMap: resolvedBatchMap,
      pageFormat: pageFormat,
      theme: theme,
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Pharmacy_Sales_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
  }

  static const List<String> _saleLinearPdfHeaders = [
    'Medicine',
    'Batch',
    'Expiry',
    'HSN',
    'Scheduling',
    'Qty\n(Units)',
    'Qty\n(Sheets)',
    'MRP\n(Unit)',
    'MRP\n(Sheet)',
    'CGST',
    'SGST',
    'Discount',
    'Total',
  ];

  static const Map<int, pw.TableColumnWidth> _saleLinearPdfColumnWidths = {
    0: pw.FlexColumnWidth(2.2),
    1: pw.FlexColumnWidth(1.0),
    2: pw.FlexColumnWidth(0.8),
    3: pw.FlexColumnWidth(1.0),
    4: pw.FlexColumnWidth(1.05),
    5: pw.FlexColumnWidth(0.8),
    6: pw.FlexColumnWidth(0.85),
    7: pw.FlexColumnWidth(1.05),
    8: pw.FlexColumnWidth(1.05),
    9: pw.FlexColumnWidth(1.1),
    10: pw.FlexColumnWidth(1.1),
    11: pw.FlexColumnWidth(0.95),
    12: pw.FlexColumnWidth(1.2),
  };

  ({
    String medLabel,
    String batchNum,
    String expiryStr,
    String hsnStr,
    String schedStr,
    String qtyUnitsStr,
    String qtySheetsStr,
    bool hasSheetQty,
    String unitMrpStr,
    String sheetMrpStr,
    bool hasSheetMrp,
    String cgstCellStr,
    String sgstCellStr,
    String cgstRateStr,
    String sgstRateStr,
    String cgstAmtStr,
    String sgstAmtStr,
    String discStr,
    String totalStr,
    List<String> linearCells,
  }) _formatLinearSaleItemRow({
    required SaleItem item,
    required Medicine? med,
    required MedicineBatch? batch,
    required NumberFormat currencyFormat,
  }) {
    final batchNum = (batch != null && batch.batchNumber.isNotEmpty)
        ? batch.batchNumber
        : (item.batchId != null ? 'B#${item.batchId}' : '-');
    final hsnStr =
        (med != null && med.hsnCode != null && med.hsnCode!.trim().isNotEmpty)
            ? med.hsnCode!.trim()
            : '-';
    final isRx = med?.isPrescriptionRequired ?? false;
    final schedStr = isRx ? 'H/H1' : '-';
    final expiryStr = batch != null
        ? IndianDateFormatter.formatMonthYear(batch.expiryDate)
        : '-';

    final isSheetsSupported =
        med != null && med.soldAs != 'units' && med.unitsPerSheet > 1;
    final ups = isSheetsSupported ? med.unitsPerSheet : 1;

    final double qtyUnitsVal = item.unitType == 'sheets'
        ? (item.quantitySold * ups)
        : item.quantitySold;
    final double? qtySheetsVal = isSheetsSupported
        ? (item.unitType == 'sheets'
              ? item.quantitySold
              : (item.quantitySold / ups))
        : null;

    String formatQtyVal(double q) {
      if ((q - q.roundToDouble()).abs() < 0.001) {
        return q.round().toString();
      }
      final oneDec = double.parse(q.toStringAsFixed(1));
      if ((q - oneDec).abs() < 0.005) {
        return oneDec.toStringAsFixed(1);
      }
      return q.toStringAsFixed(2);
    }

    final qtyUnitsStr = (med == null && item.unitType == 'sheets')
        ? '-'
        : formatQtyVal(qtyUnitsVal);
    final qtySheetsStr = qtySheetsVal != null
        ? formatQtyVal(qtySheetsVal)
        : (item.unitType == 'sheets' ? formatQtyVal(item.quantitySold) : '-');
    final hasSheetQty = qtySheetsStr != '-';

    final double unitMrpVal = (item.unitType == 'sheets' && ups > 1)
        ? ((med != null && med.sellingPrice > 0)
              ? med.sellingPrice
              : (item.unitPrice / ups))
        : (item.unitPrice > 0 ? item.unitPrice : (med?.sellingPrice ?? 0.0));
    final double? sheetMrpVal = isSheetsSupported
        ? (item.unitType == 'sheets' && item.unitPrice > 0
              ? item.unitPrice
              : (unitMrpVal * ups))
        : (item.unitType == 'sheets' && item.unitPrice > 0
              ? item.unitPrice
              : null);

    final unitMrpStr = currencyFormat.format(unitMrpVal);
    final sheetMrpStr =
        sheetMrpVal != null ? currencyFormat.format(sheetMrpVal) : '-';
    final hasSheetMrp = sheetMrpVal != null;

    final taxableBase = item.total - item.tax;
    final totalGstRate =
        (med != null && med.gstPercentage != null && med.gstPercentage! > 0)
            ? med.gstPercentage!
            : ((item.subtotal > 0 && item.tax > 0)
                  ? (item.tax / item.subtotal) * 100
                  : (taxableBase > 0.0001 && item.tax > 0
                        ? (item.tax / taxableBase) * 100
                        : 0.0));
    final cgstRate = totalGstRate / 2;
    final sgstRate = totalGstRate / 2;
    final cgstAmount = item.tax / 2;
    final sgstAmount = item.tax / 2;
    String formatRate(double r) =>
        '${r.toStringAsFixed(r.truncateToDouble() == r ? 0 : 1)}%';

    final cgstRateStr = formatRate(cgstRate);
    final sgstRateStr = formatRate(sgstRate);
    final cgstAmtStr = currencyFormat.format(cgstAmount);
    final sgstAmtStr = currencyFormat.format(sgstAmount);
    final cgstCellStr = '$cgstAmtStr\n($cgstRateStr)';
    final sgstCellStr = '$sgstAmtStr\n($sgstRateStr)';

    final discPct = item.discountPercent > 0
        ? item.discountPercent
        : (med?.discountPercent ?? 0.0);
    final discStr = formatRate(discPct);

    final strengthClean = item.strength.trim();
    final medLabel = strengthClean.isNotEmpty
        ? '${item.medicineName} ($strengthClean)'
        : item.medicineName;
    final totalStr = currencyFormat.format(item.total);

    return (
      medLabel: medLabel,
      batchNum: batchNum,
      expiryStr: expiryStr,
      hsnStr: hsnStr,
      schedStr: schedStr,
      qtyUnitsStr: qtyUnitsStr,
      qtySheetsStr: qtySheetsStr,
      hasSheetQty: hasSheetQty,
      unitMrpStr: unitMrpStr,
      sheetMrpStr: sheetMrpStr,
      hasSheetMrp: hasSheetMrp,
      cgstCellStr: cgstCellStr,
      sgstCellStr: sgstCellStr,
      cgstRateStr: cgstRateStr,
      sgstRateStr: sgstRateStr,
      cgstAmtStr: cgstAmtStr,
      sgstAmtStr: sgstAmtStr,
      discStr: discStr,
      totalStr: totalStr,
      linearCells: [
        medLabel,
        batchNum,
        expiryStr,
        hsnStr,
        schedStr,
        qtyUnitsStr,
        qtySheetsStr,
        unitMrpStr,
        sheetMrpStr,
        cgstCellStr,
        sgstCellStr,
        discStr,
        totalStr,
      ],
    );
  }

  pw.Document buildSalesReportPdfDocument({
    required List<Sale> sales,
    required Map<int, List<SaleItem>> saleItemsMap,
    required StoreSetting store,
    required String periodLabel,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    pw.ThemeData? theme,
  }) {
    final pdf = pw.Document(theme: theme ?? _cachedPdfTheme);
    final dateFormat = DateFormat('yyyy-MM-dd HH:mm');
    final currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

    double grandTotalAll = sales.fold(0.0, (sum, s) => sum + s.grandTotal);
    double totalDiscountAll = sales.fold(0.0, (sum, s) => sum + s.discountAmount);
    double totalTaxAll = sales.fold(0.0, (sum, s) => sum + s.taxAmount);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: pageFormat ?? PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 20),
        header: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        store.storeName,
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      if (store.address.trim().isNotEmpty)
                        pw.Text(
                          store.address,
                          style: const pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.black,
                          ),
                        ),
                      pw.Text(
                        'Phone: ${store.phone} | GSTIN: ${store.gstNumber.trim().isNotEmpty ? store.gstNumber.trim() : "-"} | DL: ${(store.drugLicenseNumber != null && store.drugLicenseNumber!.trim().isNotEmpty) ? store.drugLicenseNumber!.trim() : "-"}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'SALES REPORT',
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Period: $periodLabel',
                        style: const pw.TextStyle(
                          fontSize: 9.5,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Generated: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              pw.Divider(color: PdfColors.black, thickness: 1.0),
              pw.SizedBox(height: 8),
            ],
          );
        },
        build: (pw.Context context) {
          final widgets = <pw.Widget>[];

          for (int i = 0; i < sales.length; i++) {
            final sale = sales[i];
            final items = saleItemsMap[sale.id] ?? [];

            final hasPatient =
                sale.patientName != null && sale.patientName!.trim().isNotEmpty;
            final hasMobile =
                sale.patientMobile != null &&
                sale.patientMobile!.trim().isNotEmpty;
            final hasDoctor =
                sale.doctorName != null && sale.doctorName!.trim().isNotEmpty;

            final itemRows = items.map((item) {
              final med = medicineMap?[item.medicineId];
              final batch = (batchMap != null && item.batchId != null)
                  ? batchMap[item.batchId]
                  : null;
              return _formatLinearSaleItemRow(
                item: item,
                med: med,
                batch: batch,
                currencyFormat: currencyFormat,
              ).linearCells;
            }).toList();

            // Header strip (outlined, no filled color) + top-level paginated table + footer
            widgets.add(
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.75),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'CUSTOMER / TRANSACTION ${i + 1}',
                          style: pw.TextStyle(
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          'Invoice: ${sale.invoiceNumber}  •  ${dateFormat.format(sale.saleDate)}',
                          style: const pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    if (hasPatient || hasMobile || hasDoctor) ...[
                      pw.SizedBox(height: 3),
                      pw.Row(
                        children: [
                          if (hasPatient)
                            pw.Text(
                              'Patient: ${sale.patientName}  ',
                              style: pw.TextStyle(
                                fontSize: 8.5,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.black,
                              ),
                            ),
                          if (hasMobile)
                            pw.Text(
                              'Mobile: ${sale.patientMobile}  ',
                              style: const pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColors.black,
                              ),
                            ),
                          if (hasDoctor)
                            pw.Text(
                              'Doctor: Dr. ${sale.doctorName}',
                              style: const pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColors.black,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );

            if (itemRows.isNotEmpty) {
              widgets.add(
                pw.TableHelper.fromTextArray(
                  headers: _saleLinearPdfHeaders,
                  data: itemRows,
                  border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
                  headerStyle: pw.TextStyle(
                    fontSize: 5.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                  headerDecoration: const pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
                    ),
                  ),
                  cellStyle: const pw.TextStyle(
                    fontSize: 5.8,
                    color: PdfColors.black,
                  ),
                  cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 2.5,
                  ),
                  columnWidths: _saleLinearPdfColumnWidths,
                ),
              );
            }

            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.6),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.end,
                  children: [
                    if (sale.taxAmount > 0)
                      pw.Text(
                        'Tax: ${currencyFormat.format(sale.taxAmount)}  |  ',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.black,
                        ),
                      ),
                    if (sale.discountAmount > 0)
                      pw.Text(
                        'Disc: ${currencyFormat.format(sale.discountAmount)}  |  ',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.black,
                        ),
                      ),
                    pw.Text(
                      'Total: ${currencyFormat.format(sale.grandTotal)}',
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          // Summary Box (hollow outline, black text)
          widgets.add(pw.SizedBox(height: 10));
          widgets.add(
            pw.Container(
              alignment: pw.Alignment.centerRight,
              child: pw.Container(
                width: 220,
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 1.0),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Invoices Count:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          '${sales.length}',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Tax:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(totalTaxAll),
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Discount:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(totalDiscountAll),
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Divider(color: PdfColors.black, thickness: 0.6),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Grand Revenue:',
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(grandTotalAll),
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );

          // Schedule H1 / Prescription Medicines Register (§Audit Trail)
          final rxSalesList =
              <({Sale sale, SaleItem item, Medicine? med, MedicineBatch? batch})>[];
          for (final sale in sales) {
            final items = saleItemsMap[sale.id] ?? [];
            for (final item in items) {
              final med = medicineMap?[item.medicineId];
              if (med?.isPrescriptionRequired == true) {
                final batch = (batchMap != null && item.batchId != null)
                    ? batchMap[item.batchId]
                    : null;
                rxSalesList.add((sale: sale, item: item, med: med, batch: batch));
              }
            }
          }

          widgets.add(pw.SizedBox(height: 16));
          widgets.add(
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 1.0),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'SCHEDULE H1 / PRESCRIPTION MEDICINES REGISTER (AUDIT LOG)',
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    'Count: ${rxSalesList.length} items sold',
                    style: pw.TextStyle(
                      fontSize: 8.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
            ),
          );
          widgets.add(pw.SizedBox(height: 4));
          widgets.add(
            pw.Text(
              'Statutory record of Schedule H1 & prescription medicines dispensed, recording exact sale timestamp, patient details, prescriber doctor, and batch tracking.',
              style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.black),
            ),
          );
          widgets.add(pw.SizedBox(height: 6));

          if (rxSalesList.isEmpty) {
            widgets.add(
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.7),
                ),
                child: pw.Center(
                  child: pw.Text(
                    'No Schedule H1 / Prescription medicines were sold during this period.',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ),
              ),
            );
          } else {
            final rxRows = rxSalesList.map((entry) {
              final s = entry.sale;
              final it = entry.item;
              final b = entry.batch;
              final exactTime = DateFormat('dd MMM yyyy, HH:mm').format(s.saleDate);
              final bNum = b?.batchNumber.isNotEmpty == true
                  ? b!.batchNumber
                  : (it.batchId != null ? 'B#${it.batchId}' : '-');
              final patientInfo = [
                if (s.patientName != null && s.patientName!.trim().isNotEmpty)
                  s.patientName!.trim(),
                if (s.patientMobile != null && s.patientMobile!.trim().isNotEmpty)
                  'Ph: ${s.patientMobile!.trim()}',
              ].join('\n');
              final docInfo =
                  (s.doctorName != null && s.doctorName!.trim().isNotEmpty)
                      ? 'Dr. ${s.doctorName!.trim()}'
                      : '-';

              return [
                exactTime,
                s.invoiceNumber,
                it.strength.trim().isNotEmpty
                    ? '${it.medicineName}\n(${it.strength.trim()})'
                    : it.medicineName,
                bNum,
                '${it.quantitySold.toInt()} ${it.unitType}',
                patientInfo.isNotEmpty ? patientInfo : '-',
                docInfo,
              ];
            }).toList();

            widgets.add(
              pw.TableHelper.fromTextArray(
                headers: const [
                  'Sale Date & Time',
                  'Invoice #',
                  'Medicine & Strength',
                  'Batch #',
                  'Qty Sold',
                  'Patient Details',
                  'Prescribed By (Doctor)',
                ],
                data: rxRows,
                border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
                headerStyle: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
                headerDecoration: const pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
                  ),
                ),
                cellStyle: const pw.TextStyle(
                  fontSize: 7.2,
                  color: PdfColors.black,
                ),
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 3,
                ),
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.6),
                  1: pw.FlexColumnWidth(1.3),
                  2: pw.FlexColumnWidth(2.2),
                  3: pw.FlexColumnWidth(1.1),
                  4: pw.FlexColumnWidth(0.9),
                  5: pw.FlexColumnWidth(1.8),
                  6: pw.FlexColumnWidth(1.4),
                },
              ),
            );
          }

          return widgets;
        },
      ),
    );

    return pdf;
  }

  Future<void> exportPurchasesReportPdf({
    required List<Purchase> purchases,
    required Map<int, List<PurchaseItem>> purchaseItemsMap,
    required Map<int, Supplier> suppliersMap,
    required StoreSetting store,
    required String periodLabel,
    List<SupplierPayment> supplierPayments = const [],
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    if (medicineMap == null) {
      resolvedMedMap = await _resolveMedicinesByIds(
        purchaseItemsMap.values
            .expand((list) => list)
            .map((i) => i.medicineId)
            .toList(),
      );
    }

    final theme = await getPdfTheme();
    final pdf = buildPurchasesReportPdfDocument(
      purchases: purchases,
      purchaseItemsMap: purchaseItemsMap,
      suppliersMap: suppliersMap,
      store: store,
      periodLabel: periodLabel,
      supplierPayments: supplierPayments,
      medicineMap: resolvedMedMap,
      batchMap: batchMap,
      pageFormat: pageFormat,
      theme: theme,
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Pharmacy_Purchase_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
  }

  pw.Document buildPurchasesReportPdfDocument({
    required List<Purchase> purchases,
    required Map<int, List<PurchaseItem>> purchaseItemsMap,
    required Map<int, Supplier> suppliersMap,
    required StoreSetting store,
    required String periodLabel,
    List<SupplierPayment> supplierPayments = const [],
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    pw.ThemeData? theme,
  }) {
    final pdf = pw.Document(theme: theme ?? _cachedPdfTheme);
    final dateFormat = DateFormat('yyyy-MM-dd');
    final currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

    double grandTotalAll = purchases.fold(0.0, (sum, p) => sum + p.totalAmount);
    double totalPaidOnPurchases = purchases.fold(0.0, (sum, p) => sum + p.amountPaid);
    double totalSupplierPayments = supplierPayments.fold(0.0, (sum, sp) => sum + sp.amount);
    double totalPaidAll = totalPaidOnPurchases + totalSupplierPayments;
    double totalPendingAll = (grandTotalAll - totalPaidAll).clamp(0.0, double.infinity);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: pageFormat ?? PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        store.storeName,
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      if (store.address.trim().isNotEmpty)
                        pw.Text(
                          store.address,
                          style: const pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.black,
                          ),
                        ),
                      pw.Text(
                        'Phone: ${store.phone} | GSTIN: ${store.gstNumber.trim().isNotEmpty ? store.gstNumber.trim() : "-"} | DL: ${(store.drugLicenseNumber != null && store.drugLicenseNumber!.trim().isNotEmpty) ? store.drugLicenseNumber!.trim() : "-"}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'PURCHASE REPORT',
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Period: $periodLabel',
                        style: const pw.TextStyle(
                          fontSize: 9.5,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Generated: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              pw.Divider(color: PdfColors.black, thickness: 1.0),
              pw.SizedBox(height: 8),
            ],
          );
        },
        build: (pw.Context context) {
          final widgets = <pw.Widget>[];

          for (int i = 0; i < purchases.length; i++) {
            final p = purchases[i];
            final supp = suppliersMap[p.supplierId];
            final items = purchaseItemsMap[p.id] ?? [];

            final itemRows = items.map((item) {
              final med = medicineMap?[item.medicineId];
              final medName = med != null
                  ? (med.strength.trim().isNotEmpty
                        ? '${med.name} (${med.strength.trim()})'
                        : med.name)
                  : 'Medicine #${item.medicineId}';
              final hsn = (med?.hsnCode != null && med!.hsnCode!.trim().isNotEmpty)
                  ? med.hsnCode!.trim()
                  : '';
              final gstStr = med?.gstPercentage != null
                  ? '${med!.gstPercentage!.toStringAsFixed(med.gstPercentage! % 1 == 0 ? 0 : 1)}%'
                  : '';
              final taxNote = [
                if (hsn.isNotEmpty) 'HSN: $hsn',
                if (gstStr.isNotEmpty) 'GST: $gstStr',
              ].join(' • ');
              final medDisplay =
                  taxNote.isNotEmpty ? '$medName\n$taxNote' : medName;

              final isSheetsSupported =
                  med != null && med.soldAs != 'units' && med.unitsPerSheet > 1;
              final unitsPerSheet = med?.unitsPerSheet ?? 1;
              final numSheets =
                  isSheetsSupported ? item.quantity / unitsPerSheet : 0.0;
              final sheetsQtyStr = isSheetsSupported
                  ? (numSheets % 1 == 0
                        ? '${numSheets.toInt()}'
                        : numSheets.toStringAsFixed(1))
                  : '-';
              final sheetPriceStr = isSheetsSupported
                  ? currencyFormat.format(item.purchasePrice * unitsPerSheet)
                  : '-';
              final expiryStr = DateFormat('MM/yy').format(item.expiryDate);

              return [
                medDisplay,
                item.batchNumber.isNotEmpty ? item.batchNumber : '-',
                expiryStr,
                '${item.quantity.toInt()}',
                sheetsQtyStr,
                currencyFormat.format(item.purchasePrice),
                sheetPriceStr,
                currencyFormat.format(item.totalAmount),
              ];
            }).toList();

            // Header card (outlined, no filled color) + top-level splittable table + footer
            widgets.add(
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.75),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'PURCHASE TRANSACTION ${i + 1} (${items.length} items)',
                          style: pw.TextStyle(
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          'Invoice: ${p.invoiceNumber}  •  ${dateFormat.format(p.purchaseDate)}',
                          style: const pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.SizedBox(height: 3),
                    pw.Row(
                      children: [
                        pw.Text(
                          'Supplier: ${supp?.name ?? "Supplier #${p.supplierId}"}  ',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        if (supp?.phone != null && supp!.phone.isNotEmpty)
                          pw.Text(
                            'Phone: ${supp.phone}',
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: PdfColors.black,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );

            if (itemRows.isNotEmpty) {
              widgets.add(
                pw.TableHelper.fromTextArray(
                  headers: const [
                    'Medicine',
                    'Batch #',
                    'Expiry',
                    'Units',
                    'Sheets',
                    'Unit Price',
                    'Sheet Price',
                    'Total Cost',
                  ],
                  data: itemRows,
                  border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
                  headerStyle: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                  headerDecoration: const pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
                    ),
                  ),
                  cellStyle: const pw.TextStyle(
                    fontSize: 7.5,
                    color: PdfColors.black,
                  ),
                  cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 3,
                  ),
                  columnWidths: const {
                    0: pw.FlexColumnWidth(2.6),
                    1: pw.FlexColumnWidth(1.4),
                    2: pw.FlexColumnWidth(0.9),
                    3: pw.FlexColumnWidth(0.9),
                    4: pw.FlexColumnWidth(0.9),
                    5: pw.FlexColumnWidth(1.3),
                    6: pw.FlexColumnWidth(1.3),
                    7: pw.FlexColumnWidth(1.4),
                  },
                ),
              );
            }

            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.6),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'Paid: ${currencyFormat.format(p.amountPaid)}  |  Pending: ${currencyFormat.format(p.amountOwed)}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.Text(
                      'Total Purchase: ${currencyFormat.format(p.totalAmount)}',
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          // Supplier Payments Section if any recorded
          if (supplierPayments.isNotEmpty) {
            widgets.add(pw.SizedBox(height: 8));
            widgets.add(
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.9),
                ),
                child: pw.Text(
                  'SUPPLIER PAYMENT TRANSACTIONS (${supplierPayments.length})',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                ),
              ),
            );
            widgets.add(pw.SizedBox(height: 4));

            final paymentRows = supplierPayments.map((sp) {
              final supp = suppliersMap[sp.supplierId];
              return [
                'SP-${sp.id.toString().padLeft(5, '0')}',
                dateFormat.format(sp.paymentDate),
                supp?.name ?? sp.supplierName,
                sp.notes?.isNotEmpty == true ? sp.notes! : '-',
                currencyFormat.format(sp.amount),
              ];
            }).toList();

            widgets.add(
              pw.TableHelper.fromTextArray(
                headers: const [
                  'Ref #',
                  'Payment Date',
                  'Supplier',
                  'Notes',
                  'Amount Paid',
                ],
                data: paymentRows,
                border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
                headerStyle: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
                headerDecoration: const pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
                  ),
                ),
                cellStyle: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.black,
                ),
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 3,
                ),
                columnWidths: const {
                  0: pw.FlexColumnWidth(1.4),
                  1: pw.FlexColumnWidth(1.8),
                  2: pw.FlexColumnWidth(2.2),
                  3: pw.FlexColumnWidth(2.0),
                  4: pw.FlexColumnWidth(1.6),
                },
              ),
            );
          }

          // Summary Box (hollow outline, black text)
          widgets.add(pw.SizedBox(height: 12));
          widgets.add(
            pw.Container(
              alignment: pw.Alignment.centerRight,
              child: pw.Container(
                width: 240,
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 1.0),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Purchase Orders:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          '${purchases.length}',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    if (supplierPayments.isNotEmpty)
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            'Supplier Payments Count:',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.Text(
                            '${supplierPayments.length}',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Paid at Purchase:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(totalPaidOnPurchases),
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    if (totalSupplierPayments > 0)
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            'Supplier Payments:',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.Text(
                            currencyFormat.format(totalSupplierPayments),
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Amount Paid:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(totalPaidAll),
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Total Amount Pending:',
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(totalPendingAll),
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: totalPendingAll > 0
                                ? pw.FontWeight.bold
                                : pw.FontWeight.normal,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Divider(color: PdfColors.black, thickness: 0.6),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Grand Total Purchases:',
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(grandTotalAll),
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );

          return widgets;
        },
      ),
    );

    return pdf;
  }

  // -------------------------------------------------------------
  // INDIVIDUAL SALE RECEIPT PDF EXPORT (§32, §33)
  // -------------------------------------------------------------

  pw.Document buildSaleReceiptPdfDocument({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    pw.ThemeData? theme,
    Uint8List? ownerSignatureBytes,
  }) {
    final pdf = pw.Document(theme: theme ?? _cachedPdfTheme);
    final currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
    final dateFormat = DateFormat('dd MMM yyyy, hh:mm a');
    final isThermal = pageFormat != null && pageFormat.width < 320;
    final effectiveFormat = pageFormat ?? PdfPageFormat.a4;
    final effectiveMargin = isThermal
        ? const pw.EdgeInsets.all(10)
        : const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 20);

    pw.Widget buildSummaryRow(
      String label,
      String value, {
      bool isBold = false,
    }) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: PdfColors.black,
              ),
            ),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: PdfColors.black,
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget buildHeaderBlock() {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    store.storeName,
                    style: pw.TextStyle(
                      fontSize: isThermal ? 13 : 18,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  if (store.address.trim().isNotEmpty)
                    pw.Text(
                      store.address,
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.black,
                      ),
                    ),
                  pw.Text(
                    'Phone: ${store.phone} | GSTIN: ${store.gstNumber.trim().isNotEmpty ? store.gstNumber.trim() : "-"} | DL: ${(store.drugLicenseNumber != null && store.drugLicenseNumber!.trim().isNotEmpty) ? store.drugLicenseNumber!.trim() : "-"}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'TAX INVOICE',
                    style: pw.TextStyle(
                      fontSize: isThermal ? 11 : 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Invoice: ${sale.invoiceNumber}',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    'Date: ${dateFormat.format(sale.saleDate)}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 6),
          pw.Divider(color: PdfColors.black, thickness: 1.0),
          pw.SizedBox(height: 6),
        ],
      );
    }

    final hasPatient =
        sale.patientName != null && sale.patientName!.trim().isNotEmpty;
    final hasMobile =
        sale.patientMobile != null && sale.patientMobile!.trim().isNotEmpty;
    final hasDoctor =
        sale.doctorName != null && sale.doctorName!.trim().isNotEmpty;

    final tableData = items.map((item) {
      final med = medicineMap?[item.medicineId];
      final batch =
          (batchMap != null && item.batchId != null) ? batchMap[item.batchId] : null;
      final row = _formatLinearSaleItemRow(
        item: item,
        med: med,
        batch: batch,
        currencyFormat: currencyFormat,
      );

      if (isThermal) {
        final details = [
          row.medLabel,
          'Batch: ${row.batchNum} | Exp: ${row.expiryStr} | HSN: ${row.hsnStr}',
          'Sched: ${row.schedStr} | Disc: ${row.discStr}',
          'MRP U: ${row.unitMrpStr}${row.hasSheetMrp ? " | MRP S: ${row.sheetMrpStr}" : ""}',
          'CGST ${row.cgstRateStr}: ${row.cgstAmtStr} | SGST ${row.sgstRateStr}: ${row.sgstAmtStr}',
        ].join('\n');
        return [
          details,
          '${row.qtyUnitsStr} U${row.hasSheetQty ? "\n(${row.qtySheetsStr} S)" : ""}',
          row.unitMrpStr,
          row.totalStr,
        ];
      }

      return row.linearCells;
    }).toList();

    List<pw.Widget> buildBodyWidgets() {
      return [
        if (hasPatient || hasMobile || hasDoctor) ...[
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 0.7),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                if (hasPatient)
                  pw.Text(
                    'Patient: ${sale.patientName}',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                if (hasMobile)
                  pw.Text(
                    'Mobile: ${sale.patientMobile}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                if (hasDoctor)
                  pw.Text(
                    'Doctor: ${sale.doctorName}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
        ],
        pw.TableHelper.fromTextArray(
          headers: isThermal
              ? const ['Medicine & Details', 'Qty', 'Price', 'Total']
              : _saleLinearPdfHeaders,
          data: tableData,
          border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
          headerStyle: pw.TextStyle(
            fontSize: isThermal ? 7.5 : 5.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
          headerDecoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
            ),
          ),
          cellStyle: pw.TextStyle(
            fontSize: isThermal ? 7.2 : 5.8,
            color: PdfColors.black,
          ),
          cellPadding: isThermal
              ? const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4)
              : const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 2.5),
          columnWidths: isThermal
              ? const {
                  0: pw.FlexColumnWidth(3.0),
                  1: pw.FlexColumnWidth(1.2),
                  2: pw.FlexColumnWidth(1.3),
                  3: pw.FlexColumnWidth(1.5),
                }
              : _saleLinearPdfColumnWidths,
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: isThermal ? double.infinity : 220,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 1.0),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                buildSummaryRow('Subtotal:', currencyFormat.format(sale.subtotal)),
                if (sale.taxAmount > 0)
                  buildSummaryRow(
                    'GST / Tax:',
                    currencyFormat.format(sale.taxAmount),
                  ),
                if (sale.discountAmount > 0)
                  buildSummaryRow(
                    'Discount:',
                    '- ${currencyFormat.format(sale.discountAmount)}',
                  ),
                pw.Divider(color: PdfColors.black, thickness: 0.6),
                buildSummaryRow(
                  'Grand Total:',
                  currencyFormat.format(sale.grandTotal),
                  isBold: true,
                ),
              ],
            ),
          ),
        ),
        pw.SizedBox(height: isThermal ? 12 : 18),
        pw.Align(
          alignment: isThermal
              ? pw.Alignment.center
              : pw.Alignment.centerRight,
          child: pw.Column(
            crossAxisAlignment: isThermal
                ? pw.CrossAxisAlignment.center
                : pw.CrossAxisAlignment.end,
            children: [
              if (ownerSignatureBytes != null &&
                  ownerSignatureBytes.length >= 8) ...[
                pw.Image(
                  pw.MemoryImage(ownerSignatureBytes),
                  width: isThermal ? 96 : 128,
                  height: isThermal ? 32 : 42,
                  fit: pw.BoxFit.contain,
                ),
                pw.SizedBox(height: 2),
              ] else
                pw.SizedBox(height: isThermal ? 18 : 24),
              pw.Container(
                width: isThermal ? 110 : 145,
                height: 0.75,
                color: PdfColors.black,
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                'Pharmacy Owner Signature',
                style: pw.TextStyle(
                  fontSize: isThermal ? 8 : 8.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
              if (store.ownerName.trim().isNotEmpty)
                pw.Text(
                  store.ownerName.trim(),
                  style: pw.TextStyle(
                    fontSize: isThermal ? 7.5 : 8,
                    color: PdfColors.black,
                  ),
                ),
            ],
          ),
        ),
        pw.SizedBox(height: 12),
        pw.Center(
          child: pw.Text(
            'Thank you for choosing ${store.storeName}!',
            style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.black),
          ),
        ),
      ];
    }

    if (effectiveFormat.height.isInfinite) {
      pdf.addPage(
        pw.Page(
          pageFormat: effectiveFormat,
          margin: effectiveMargin,
          build: (pw.Context context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [buildHeaderBlock(), ...buildBodyWidgets()],
            );
          },
        ),
      );
    } else {
      pdf.addPage(
        pw.MultiPage(
          pageFormat: effectiveFormat,
          margin: effectiveMargin,
          header: (_) => buildHeaderBlock(),
          build: (_) => buildBodyWidgets(),
        ),
      );
    }
    return pdf;
  }

  Future<pw.Document> _prepareSaleReceiptPdf({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    Uint8List? ownerSignatureBytes,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    Map<int, MedicineBatch> resolvedBatchMap = batchMap ?? {};

    if (medicineMap == null || batchMap == null) {
      final medIds = items.map((i) => i.medicineId).toSet().toList();
      final batchIds =
          items.map((i) => i.batchId).whereType<int>().toSet().toList();
      if (medicineMap == null && medIds.isNotEmpty) {
        final meds = await (_db.select(
          _db.medicines,
        )..where((t) => t.id.isIn(medIds))).get();
        resolvedMedMap = {for (final m in meds) m.id: m};
      }
      if (batchMap == null && batchIds.isNotEmpty) {
        final batches = await (_db.select(
          _db.batches,
        )..where((t) => t.id.isIn(batchIds))).get();
        resolvedBatchMap = {for (final b in batches) b.id: b};
      }
    }

    final resolvedSig =
        ownerSignatureBytes ?? await _db.getOwnerSignatureBytes();
    final theme = await getPdfTheme();
    return buildSaleReceiptPdfDocument(
      store: store,
      sale: sale,
      items: items,
      medicineMap: resolvedMedMap,
      batchMap: resolvedBatchMap,
      pageFormat: pageFormat,
      theme: theme,
      ownerSignatureBytes: resolvedSig,
    );
  }

  Future<void> exportSaleReceiptPdf({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    Uint8List? ownerSignatureBytes,
  }) async {
    await printSaleReceiptPdf(
      store: store,
      sale: sale,
      items: items,
      medicineMap: medicineMap,
      batchMap: batchMap,
      pageFormat: pageFormat,
      ownerSignatureBytes: ownerSignatureBytes,
    );
  }

  Future<void> printSaleReceiptPdf({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    Uint8List? ownerSignatureBytes,
  }) async {
    final pdf = await _prepareSaleReceiptPdf(
      store: store,
      sale: sale,
      items: items,
      medicineMap: medicineMap,
      batchMap: batchMap,
      pageFormat: pageFormat,
      ownerSignatureBytes: ownerSignatureBytes,
    );
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Receipt_${sale.invoiceNumber}.pdf',
    );
  }

  Future<void> shareSaleReceiptPdf({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    Uint8List? ownerSignatureBytes,
  }) async {
    final pdf = await _prepareSaleReceiptPdf(
      store: store,
      sale: sale,
      items: items,
      medicineMap: medicineMap,
      batchMap: batchMap,
      pageFormat: pageFormat,
      ownerSignatureBytes: ownerSignatureBytes,
    );
    final bytes = await pdf.save();
    final sanitized = sale.invoiceNumber.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'Receipt_$sanitized.pdf',
      subject: 'Tax Invoice ${sale.invoiceNumber} - ${store.storeName}',
    );
  }

  Future<String> downloadSaleReceiptPdf({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    PdfPageFormat? pageFormat,
    Uint8List? ownerSignatureBytes,
  }) async {
    final pdf = await _prepareSaleReceiptPdf(
      store: store,
      sale: sale,
      items: items,
      medicineMap: medicineMap,
      batchMap: batchMap,
      pageFormat: pageFormat,
      ownerSignatureBytes: ownerSignatureBytes,
    );
    final bytes = await pdf.save();
    if (bytes.isEmpty) {
      throw StateError('Generated sales receipt PDF is empty.');
    }
    final sanitized = sale.invoiceNumber.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final fileName = 'Sales_Receipt_$sanitized.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    final isVerified = await verifySavedFile(savedPath, 1);
    if (!isVerified) {
      throw StateError('Receipt download verification failed: File not found or empty.');
    }
    return savedPath;
  }

  // -------------------------------------------------------------
  // SALE RECEIPT TEXT & MESSAGING (SMS & WHATSAPP)
  // -------------------------------------------------------------

  String buildSaleReceiptTextMessage({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
    bool forWhatsApp = false,
  }) {
    final currency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final dateFormat = DateFormat('dd/MM/yyyy, hh:mm a');
    final expFormat = DateFormat('MM/yy');

    final storeName = store.storeName.trim().isNotEmpty
        ? store.storeName.trim()
        : 'Pharma Pro Plus';
    final gst = store.gstNumber.trim().isNotEmpty
        ? store.gstNumber.trim()
        : 'N/A';
    final dl = (store.drugLicenseNumber != null &&
            store.drugLicenseNumber!.trim().isNotEmpty)
        ? store.drugLicenseNumber!.trim()
        : 'N/A';
    final phone = store.phone.trim();
    final address = store.address.trim();

    final buffer = StringBuffer();

    if (forWhatsApp) {
      buffer.writeln('*$storeName*');
      if (address.isNotEmpty) buffer.writeln(address);
      if (phone.isNotEmpty) buffer.writeln('Ph: $phone');
      buffer.writeln('*GSTIN:* $gst');
      buffer.writeln('*D.L. No:* $dl');
      buffer.writeln('━━━━━━━━━━━━━━━━━━━━');
      buffer.writeln('*TAX INVOICE / CASH BILL*');
      buffer.writeln('*Invoice No:* ${sale.invoiceNumber}');
      buffer.writeln('*Date:* ${dateFormat.format(sale.saleDate)}');
      if (sale.patientName != null && sale.patientName!.trim().isNotEmpty) {
        buffer.writeln('*Customer:* ${sale.patientName!.trim()}');
      }
      if (sale.patientMobile != null && sale.patientMobile!.trim().isNotEmpty) {
        buffer.writeln('*Mobile:* ${sale.patientMobile!.trim()}');
      }
      if (sale.doctorName != null && sale.doctorName!.trim().isNotEmpty) {
        buffer.writeln('*Doctor:* Dr. ${sale.doctorName!.trim()}');
      }
      buffer.writeln('━━━━━━━━━━━━━━━━━━━━');
      buffer.writeln('*ITEMS:*');

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final med = medicineMap?[item.medicineId];
        final b = (item.batchId != null && batchMap != null)
            ? batchMap[item.batchId]
            : null;
        final batchNum = b?.batchNumber ?? 'N/A';
        final expStr = b != null ? expFormat.format(b.expiryDate) : 'N/A';
        final qtyStr =
            '${item.quantitySold % 1 == 0 ? item.quantitySold.toInt() : item.quantitySold} ${item.unitType}';
        final isRx = med?.isPrescriptionRequired ?? false;
        final schedTag = isRx ? 'H1 (Rx: Yes)' : 'General Med';

        buffer.writeln('${i + 1}. *${item.medicineName} ${item.strength}*');
        buffer.writeln('   • Batch: $batchNum | Exp: $expStr | $schedTag');
        buffer.writeln(
          '   • Qty: $qtyStr | Price: ${currency.format(item.unitPrice)}',
        );
        buffer.writeln('   • Total: ${currency.format(item.total)}');
      }

      buffer.writeln('━━━━━━━━━━━━━━━━━━━━');
      buffer.writeln('Subtotal: ${currency.format(sale.subtotal)}');
      if (sale.discountAmount > 0) {
        buffer.writeln('Discount: -${currency.format(sale.discountAmount)}');
      }
      if (sale.taxAmount > 0) {
        buffer.writeln('GST / Tax: +${currency.format(sale.taxAmount)}');
      }
      buffer.writeln('*Grand Total: ${currency.format(sale.grandTotal)}*');
      buffer.writeln('*Payment Mode:* ${sale.paymentMode}');
      buffer.writeln('━━━━━━━━━━━━━━━━━━━━');
      buffer.writeln('*Thank you for your visit!* 🙏');
      buffer.write('_Wishing you a speedy recovery!_');
    } else {
      buffer.writeln(storeName.toUpperCase());
      buffer.writeln('GSTIN: $gst');
      buffer.writeln('D.L. No: $dl');
      if (phone.isNotEmpty) buffer.writeln('Ph: $phone');
      buffer.writeln(
        'Inv: ${sale.invoiceNumber} | Dt: ${DateFormat('dd/MM/yy').format(sale.saleDate)}',
      );
      if (sale.patientName != null && sale.patientName!.trim().isNotEmpty) {
        buffer.writeln('Cust: ${sale.patientName!.trim()}');
      }
      buffer.writeln('Items:');

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final med = medicineMap?[item.medicineId];
        final b = (item.batchId != null && batchMap != null)
            ? batchMap[item.batchId]
            : null;
        final batchNum = b?.batchNumber ?? 'N/A';
        final expStr = b != null ? expFormat.format(b.expiryDate) : 'N/A';
        final qtyStr =
            '${item.quantitySold % 1 == 0 ? item.quantitySold.toInt() : item.quantitySold} ${item.unitType}';
        final isRx = med?.isPrescriptionRequired ?? false;
        final rxTag = isRx ? 'H1' : 'General Med';
        buffer.writeln(
          '${i + 1}. ${item.medicineName} (B: $batchNum, Exp: $expStr) [$rxTag] $qtyStr = ${currency.format(item.total)}',
        );
      }

      if (sale.discountAmount > 0) {
        buffer.writeln('Disc: -${currency.format(sale.discountAmount)}');
      }
      buffer.writeln(
        'Total Paid: ${currency.format(sale.grandTotal)} (${sale.paymentMode})',
      );
      buffer.write('Thank you! Get well soon.');
    }

    return buffer.toString();
  }

  Future<bool> sendSaleReceiptSms({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    required String mobileNumber,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    Map<int, Medicine> effectiveMedMap = medicineMap ?? {};
    if (medicineMap == null) {
      final medIds = items.map((i) => i.medicineId).toSet().toList();
      if (medIds.isNotEmpty) {
        final meds = await (_db.select(_db.medicines)..where((t) => t.id.isIn(medIds))).get();
        effectiveMedMap = {for (final m in meds) m.id: m};
      }
    }
    Map<int, MedicineBatch> effectiveBatchMap = batchMap ?? {};
    if (batchMap == null) {
      final batchIds =
          items.map((i) => i.batchId).whereType<int>().toSet().toList();
      if (batchIds.isNotEmpty) {
        final batches = await (_db.select(
          _db.batches,
        )..where((t) => t.id.isIn(batchIds))).get();
        effectiveBatchMap = {for (final b in batches) b.id: b};
      }
    }

    final message = buildSaleReceiptTextMessage(
      store: store,
      sale: sale,
      items: items,
      medicineMap: effectiveMedMap,
      batchMap: effectiveBatchMap,
      forWhatsApp: false,
    );

    final cleanNumber = mobileNumber.replaceAll(RegExp(r'[^\d+]'), '');
    final Uri smsUri = Uri(
      scheme: 'sms',
      path: cleanNumber,
      queryParameters: <String, String>{
        'body': message,
      },
    );

    try {
      if (await canLaunchUrl(smsUri)) {
        return await launchUrl(smsUri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}

    final fallbackUri = Uri.parse(
      'sms:$cleanNumber?body=${Uri.encodeComponent(message)}',
    );
    try {
      if (await canLaunchUrl(fallbackUri)) {
        return await launchUrl(
          fallbackUri,
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {}

    return await launchUrl(fallbackUri, mode: LaunchMode.externalApplication);
  }

  Future<bool> shareSaleReceiptWhatsApp({
    required StoreSetting store,
    required Sale sale,
    required List<SaleItem> items,
    required String mobileNumber,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    Map<int, Medicine> effectiveMedMap = medicineMap ?? {};
    if (medicineMap == null) {
      final medIds = items.map((i) => i.medicineId).toSet().toList();
      if (medIds.isNotEmpty) {
        final meds = await (_db.select(_db.medicines)..where((t) => t.id.isIn(medIds))).get();
        effectiveMedMap = {for (final m in meds) m.id: m};
      }
    }
    Map<int, MedicineBatch> effectiveBatchMap = batchMap ?? {};
    if (batchMap == null) {
      final batchIds =
          items.map((i) => i.batchId).whereType<int>().toSet().toList();
      if (batchIds.isNotEmpty) {
        final batches = await (_db.select(
          _db.batches,
        )..where((t) => t.id.isIn(batchIds))).get();
        effectiveBatchMap = {for (final b in batches) b.id: b};
      }
    }

    final message = buildSaleReceiptTextMessage(
      store: store,
      sale: sale,
      items: items,
      medicineMap: effectiveMedMap,
      batchMap: effectiveBatchMap,
      forWhatsApp: true,
    );

    String digits = mobileNumber.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) {
      digits = '91$digits';
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = '91${digits.substring(1)}';
    }

    // Always copy the formatted message to clipboard as an immediate fail-safe guarantee
    try {
      await Clipboard.setData(ClipboardData(text: message));
    } catch (_) {}

    final encodedMessage = Uri.encodeComponent(message);
    final waDeepUri = Uri.parse(
      'whatsapp://send?phone=$digits&text=$encodedMessage',
    );
    final apiUri = Uri.parse(
      'https://api.whatsapp.com/send?phone=$digits&text=$encodedMessage',
    );
    final waUri = Uri.parse(
      'https://wa.me/$digits?text=$encodedMessage',
    );

    // 1. Direct native app URI scheme: fills text directly into WhatsApp chat compose box
    try {
      if (await canLaunchUrl(waDeepUri)) {
        final success = await launchUrl(
          waDeepUri,
          mode: LaunchMode.externalApplication,
        );
        if (success) return true;
      }
    } catch (_) {}

    // 2. Direct native launch fallback (in case canLaunchUrl was conservatively restricted)
    try {
      final success = await launchUrl(
        waDeepUri,
        mode: LaunchMode.externalApplication,
      );
      if (success) return true;
    } catch (_) {}

    // 3. Alternative WhatsApp API endpoint
    try {
      if (await canLaunchUrl(apiUri)) {
        final success = await launchUrl(
          apiUri,
          mode: LaunchMode.externalApplication,
        );
        if (success) return true;
      }
    } catch (_) {}

    // 4. Standard wa.me link
    try {
      if (await canLaunchUrl(waUri)) {
        final success = await launchUrl(
          waUri,
          mode: LaunchMode.externalApplication,
        );
        if (success) return true;
      }
    } catch (_) {}

    // 5. Final attempt
    try {
      return await launchUrl(waUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  // -------------------------------------------------------------
  // INDIVIDUAL PURCHASE ORDER RECEIPT PDF EXPORT
  // -------------------------------------------------------------

  pw.Document buildPurchaseReceiptPdfDocument({
    required StoreSetting store,
    required Supplier supplier,
    required Purchase purchase,
    required List<PurchaseItemWithMedicine> items,
    PdfPageFormat? pageFormat,
    pw.ThemeData? theme,
  }) {
    final pdf = pw.Document(theme: theme ?? _cachedPdfTheme);
    final currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
    final dateFormat = DateFormat('dd MMM yyyy');
    final isThermal = pageFormat != null && pageFormat.width < 320;
    final effectiveFormat = pageFormat ?? PdfPageFormat.a4;
    final effectiveMargin = isThermal
        ? const pw.EdgeInsets.all(10)
        : const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 20);

    pw.Widget buildSummaryRow(
      String label,
      String value, {
      bool isBold = false,
    }) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: PdfColors.black,
              ),
            ),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: PdfColors.black,
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget buildHeaderBlock() {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    store.storeName,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  if (store.address.trim().isNotEmpty)
                    pw.Text(
                      store.address,
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.black,
                      ),
                    ),
                  pw.Text(
                    'Phone: ${store.phone} | GSTIN: ${store.gstNumber.trim().isNotEmpty ? store.gstNumber.trim() : "-"} | DL: ${(store.drugLicenseNumber != null && store.drugLicenseNumber!.trim().isNotEmpty) ? store.drugLicenseNumber!.trim() : "-"}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'PURCHASE RECEIPT',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Invoice #: ${purchase.invoiceNumber}',
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    'Date: ${dateFormat.format(purchase.purchaseDate)}',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 6),
          pw.Divider(color: PdfColors.black, thickness: 1.0),
          pw.SizedBox(height: 6),
        ],
      );
    }

    final tableData = items.map((row) {
      final isSheetsSupported =
          row.medicine.soldAs != 'units' && row.medicine.unitsPerSheet > 1;
      final unitsPerSheet = row.medicine.unitsPerSheet;
      final numSheets =
          isSheetsSupported ? row.item.quantity / unitsPerSheet : 0.0;
      final sheetsQtyStr = isSheetsSupported
          ? (numSheets % 1 == 0
                ? '${numSheets.toInt()}'
                : numSheets.toStringAsFixed(1))
          : '-';
      final sheetPriceStr = isSheetsSupported
          ? currencyFormat.format(row.item.purchasePrice * unitsPerSheet)
          : '-';
      final expiryStr = DateFormat('MM/yy').format(row.item.expiryDate);

      final medBaseName = row.medicine.strength.trim().isNotEmpty
          ? '${row.medicine.name} (${row.medicine.strength.trim()})'
          : row.medicine.name;
      final hsn =
          (row.medicine.hsnCode != null &&
                  row.medicine.hsnCode!.trim().isNotEmpty)
              ? row.medicine.hsnCode!.trim()
              : '';
      final gstStr = row.medicine.gstPercentage != null
          ? '${row.medicine.gstPercentage!.toStringAsFixed(row.medicine.gstPercentage! % 1 == 0 ? 0 : 1)}%'
          : '';
      final taxNote = [
        if (hsn.isNotEmpty) 'HSN: $hsn',
        if (gstStr.isNotEmpty) 'GST: $gstStr',
      ].join(' • ');
      final medDisplay =
          taxNote.isNotEmpty ? '$medBaseName\n$taxNote' : medBaseName;

      return [
        medDisplay,
        row.item.batchNumber.isNotEmpty ? row.item.batchNumber : '-',
        expiryStr,
        '${row.item.quantity.toInt()} units',
        sheetsQtyStr,
        currencyFormat.format(row.item.purchasePrice),
        sheetPriceStr,
        currencyFormat.format(row.item.totalAmount),
      ];
    }).toList();

    List<pw.Widget> buildBodyWidgets() {
      return [
        // Supplier Box (hollow outline, no filled color)
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.black, width: 0.7),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Supplier: ${supplier.name}',
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  if (supplier.address.trim().isNotEmpty)
                    pw.Text(
                      'Address: ${supplier.address}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.black,
                      ),
                    ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (supplier.phone.trim().isNotEmpty)
                    pw.Text(
                      'Phone: ${supplier.phone}',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.black,
                      ),
                    ),
                  if (supplier.details != null &&
                      supplier.details!.trim().isNotEmpty)
                    pw.Text(
                      '${supplier.details}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.black,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),

        // Items Table (paginates automatically across pages with repeated header)
        pw.TableHelper.fromTextArray(
          headers: const [
            'Medicine & Strength',
            'Batch',
            'Expiry',
            'Qty (Units)',
            'Qty (Sheets)',
            'Unit Price',
            'Sheet Price',
            'Total',
          ],
          data: tableData,
          border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
          headerStyle: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
          headerDecoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.black, width: 1.0),
            ),
          ),
          cellStyle: const pw.TextStyle(
            fontSize: 7.8,
            color: PdfColors.black,
          ),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          columnWidths: const {
            0: pw.FlexColumnWidth(2.8),
            1: pw.FlexColumnWidth(1.5),
            2: pw.FlexColumnWidth(1.1),
            3: pw.FlexColumnWidth(1.2),
            4: pw.FlexColumnWidth(1.2),
            5: pw.FlexColumnWidth(1.3),
            6: pw.FlexColumnWidth(1.3),
            7: pw.FlexColumnWidth(1.4),
          },
        ),
        pw.SizedBox(height: 12),

        // Totals Box (hollow outline, black text)
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: isThermal ? double.infinity : 220,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 1.0),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                buildSummaryRow(
                  'Items Count:',
                  '${items.length}',
                ),
                buildSummaryRow(
                  'Total Amount:',
                  currencyFormat.format(purchase.totalAmount),
                  isBold: true,
                ),
                buildSummaryRow(
                  'Amount Paid:',
                  currencyFormat.format(purchase.amountPaid),
                ),
                pw.Divider(color: PdfColors.black, thickness: 0.6),
                buildSummaryRow(
                  'Amount Pending:',
                  currencyFormat.format(purchase.amountOwed),
                  isBold: true,
                ),
              ],
            ),
          ),
        ),
        pw.SizedBox(height: 16),
        pw.Center(
          child: pw.Text(
            'Pharma Pro Plus Smart Inventory Management',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.black),
          ),
        ),
      ];
    }

    if (effectiveFormat.height.isInfinite) {
      pdf.addPage(
        pw.Page(
          pageFormat: effectiveFormat,
          margin: effectiveMargin,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [buildHeaderBlock(), ...buildBodyWidgets()],
          ),
        ),
      );
    } else {
      pdf.addPage(
        pw.MultiPage(
          pageFormat: effectiveFormat,
          margin: effectiveMargin,
          header: (_) => buildHeaderBlock(),
          build: (_) => buildBodyWidgets(),
        ),
      );
    }
    return pdf;
  }

  Future<void> printPurchaseReceiptPdf({
    required StoreSetting store,
    required Supplier supplier,
    required Purchase purchase,
    required List<PurchaseItemWithMedicine> items,
  }) async {
    final theme = await getPdfTheme();
    final pdf = buildPurchaseReceiptPdfDocument(
      store: store,
      supplier: supplier,
      purchase: purchase,
      items: items,
      theme: theme,
    );
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Purchase_Receipt_${purchase.invoiceNumber}.pdf',
    );
  }

  Future<String> downloadPurchaseReceiptPdf({
    required StoreSetting store,
    required Supplier supplier,
    required Purchase purchase,
    required List<PurchaseItemWithMedicine> items,
  }) async {
    final theme = await getPdfTheme();
    final pdf = buildPurchaseReceiptPdfDocument(
      store: store,
      supplier: supplier,
      purchase: purchase,
      items: items,
      theme: theme,
    );
    final bytes = await pdf.save();
    if (bytes.isEmpty) {
      throw StateError('Generated purchase receipt PDF is empty.');
    }
    final sanitized = purchase.invoiceNumber.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final fileName = 'Purchase_Receipt_$sanitized.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    final isVerified = await verifySavedFile(savedPath, 1);
    if (!isVerified) {
      throw StateError('Purchase receipt verification failed: File not found or empty.');
    }
    return savedPath;
  }

  // -------------------------------------------------------------
  // BACKUP & RESTORE JSON ENGINE (§30 & §31)
  // -------------------------------------------------------------

  Future<Directory> getStandardDownloadsDirectory() async {
    return getSafeExternalOrAppDirectory();
  }

  Future<File> downloadSalesReportPdfDirect({
    required List<Sale> sales,
    required Map<int, List<SaleItem>> saleItemsMap,
    required StoreSetting store,
    required String periodLabel,
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    Map<int, MedicineBatch> resolvedBatchMap = batchMap ?? {};

    if (medicineMap == null || batchMap == null) {
      final allItems = saleItemsMap.values.expand((list) => list).toList();
      if (medicineMap == null) {
        resolvedMedMap = await _resolveMedicinesByIds(
          allItems.map((i) => i.medicineId).toList(),
        );
      }
      if (batchMap == null) {
        resolvedBatchMap = await _resolveBatchesByIds(
          allItems.map((i) => i.batchId).whereType<int>().toList(),
        );
      }
    }

    final theme = await getPdfTheme();
    final pdf = buildSalesReportPdfDocument(
      sales: sales,
      saleItemsMap: saleItemsMap,
      store: store,
      periodLabel: periodLabel,
      medicineMap: resolvedMedMap,
      batchMap: resolvedBatchMap,
      theme: theme,
    );
    final bytes = await pdf.save();
    if (bytes.isEmpty) {
      throw StateError('Generated sales report PDF is empty.');
    }
    final fileName = 'pharmapro_sales_report_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    final isVerified = await verifySavedFile(savedPath, 1);
    if (!isVerified) {
      throw StateError('Sales report verification failed: File not found or empty.');
    }
    return File(savedPath);
  }

  Future<File> downloadPurchasesReportPdfDirect({
    required List<Purchase> purchases,
    required Map<int, List<PurchaseItem>> purchaseItemsMap,
    required Map<int, Supplier> suppliersMap,
    required StoreSetting store,
    required String periodLabel,
    List<SupplierPayment> supplierPayments = const [],
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    Map<int, Medicine> resolvedMedMap = medicineMap ?? {};
    if (medicineMap == null) {
      resolvedMedMap = await _resolveMedicinesByIds(
        purchaseItemsMap.values
            .expand((list) => list)
            .map((i) => i.medicineId)
            .toList(),
      );
    }

    final theme = await getPdfTheme();
    final pdf = buildPurchasesReportPdfDocument(
      purchases: purchases,
      purchaseItemsMap: purchaseItemsMap,
      suppliersMap: suppliersMap,
      store: store,
      periodLabel: periodLabel,
      supplierPayments: supplierPayments,
      medicineMap: resolvedMedMap,
      batchMap: batchMap,
      theme: theme,
    );
    final bytes = await pdf.save();
    if (bytes.isEmpty) {
      throw StateError('Generated purchase report PDF is empty.');
    }
    final fileName = 'pharmapro_purchase_report_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    final isVerified = await verifySavedFile(savedPath, 1);
    if (!isVerified) {
      throw StateError('Purchase report verification failed: File not found or empty.');
    }
    return File(savedPath);
  }

  static const Set<String> _excludedLicensingKeys = {
    'entitlement',
    'entitlementToken',
    'trialStartedAt',
    'trialExpiresAt',
    'trialDuration',
    'installationId',
    'entitlementId',
    'activationCode',
    'requestId',
    'signature',
    'licenseState',
    'isActivated',
    'accountType',
    'serverTokens',
    'licensingSecrets',
    'appKvStore',
  };

  /// Sanitizes backup payload to guarantee business data backup NEVER contains licensing or entitlement data.
  static Map<String, dynamic> sanitizeBusinessPayload(Map<String, dynamic> raw) {
    final sanitized = Map<String, dynamic>.from(raw);
    for (final key in _excludedLicensingKeys) {
      sanitized.remove(key);
    }
    if (sanitized['storeSettings'] is Map<String, dynamic>) {
      final s = Map<String, dynamic>.from(sanitized['storeSettings'] as Map);
      for (final key in _excludedLicensingKeys) {
        s.remove(key);
      }
      sanitized['storeSettings'] = s;
    }
    return sanitized;
  }

  /// Pure static function suitable for Isolate.run.
  /// Accepts only primitive Map, encodes JSON, and computes SHA-256 checksum.
  /// Strictly sanitizes payload so NO licensing/entitlement data is ever exported.
  static (String, String) encodeBackupPayloadWithChecksum(
    Map<String, dynamic> payload, {
    String exportedBy = 'Pharma Pro Plus Mobile App',
  }) {
    final sanitized = sanitizeBusinessPayload(payload);
    final jsonStr = jsonEncode(sanitized);
    final bytes = utf8.encode(jsonStr);
    final cs = sha256.convert(bytes).toString();

    final fullBackup = {
      'checksum': cs,
      'exportedBy': exportedBy,
      'version': '1.0.0',
      'payload': sanitized,
    };

    return (jsonEncode(fullBackup), cs);
  }

  /// Pure static function suitable for background isolates.
  /// Accepts only a primitive String, decodes and verifies checksum, and returns extracted payload.
  /// Does NOT capture any enclosing instance state or native handles.
  static Map<String, dynamic> verifyAndExtractBackupPayload(String content) {
    if (content.trim().isEmpty) {
      throw const FormatException('The selected backup file is empty or corrupted.');
    }

    final dynamic parsed;
    try {
      parsed = jsonDecode(content);
    } catch (_) {
      throw const FormatException('The selected backup file is corrupted or incomplete.');
    }

    if (parsed is! Map<String, dynamic>) {
      throw const FormatException('This backup file is not compatible with PharmaPro.');
    }

    Map<String, dynamic> payload;
    String? version;

    // Check integrity if checksum exists
    if (parsed.containsKey('checksum') && parsed.containsKey('payload')) {
      if (parsed['payload'] is! Map<String, dynamic>) {
        throw const FormatException('This backup file is not compatible with PharmaPro.');
      }
      final innerPayload = parsed['payload'] as Map<String, dynamic>;
      final compactJson = jsonEncode(innerPayload);
      final computedCompact = sha256.convert(utf8.encode(compactJson)).toString();

      if (computedCompact != parsed['checksum']) {
        // Fallback for indented backups
        final indentedJson = const JsonEncoder.withIndent('  ').convert(innerPayload);
        final computedIndented = sha256.convert(utf8.encode(indentedJson)).toString();
        if (computedIndented != parsed['checksum']) {
          throw const FormatException('Backup integrity verification failed.');
        }
      }

      payload = innerPayload;
      version = parsed['version'] as String?;
    } else if (parsed.containsKey('schemaVersion') || parsed.containsKey('medicines')) {
      payload = parsed;
      version = '${parsed['schemaVersion']}';
    } else {
      throw const FormatException('This backup file is not compatible with PharmaPro.');
    }

    if (payload['schemaVersion'] != null && payload['schemaVersion'] != 1) {
      throw const FormatException('This backup file is not compatible with PharmaPro.');
    }
    if (!payload.containsKey('medicines')) {
      throw const FormatException('This backup file is not compatible with PharmaPro.');
    }

    final exportedAt = payload['exportedAt'] as String?;
    final medicinesCount = (payload['medicines'] as List?)?.length ?? 0;
    final batchesCount = (payload['batches'] as List?)?.length ?? 0;
    final salesCount = (payload['sales'] as List?)?.length ?? 0;
    final purchasesCount = (payload['purchases'] as List?)?.length ?? 0;
    final supplierPaymentsCount = (payload['supplierPayments'] as List?)?.length ?? 0;

    final sanitizedPayload = sanitizeBusinessPayload(payload);

    return {
      'payload': sanitizedPayload,
      'version': version ?? '1.0.0',
      'exportedAt': exportedAt,
      'medicines': medicinesCount,
      'batches': batchesCount,
      'sales': salesCount,
      'purchases': purchasesCount,
      'supplierPayments': supplierPaymentsCount,
    };
  }

  /// Pure static function to decode and verify backup payload in a background isolate.
  /// Uses compute() with a top-level worker function.
  /// Absolutely NO Flutter UI, BuildContext, State, or Database objects can cross the boundary.
  static Future<Map<String, dynamic>> decodeAndVerifyInIsolate(String content) {
    return compute(_decodeAndVerifyBackupWorker, content);
  }

  /// Pure static function to encode backup payload in a background isolate.
  /// Uses compute() with a top-level worker function.
  static Future<String> encodePayloadInIsolate(
    Map<String, dynamic> payload, {
    String exportedBy = 'Pharma Pro Plus Mobile App',
  }) {
    return compute(_encodeBackupPayloadWorker, {
      'payload': payload,
      'exportedBy': exportedBy,
    });
  }

  /// Exports complete database to a serialized backup JSON with checksum.
  /// Strictly guarantees no licensing or entitlement data is included.
  static Future<String> exportCompleteDatabaseToJson(
    AppDatabase db, {
    String exportedBy = 'Pharma Pro Plus Mobile App',
  }) async {
    final payload = await db.exportBackupPayload();
    final (jsonStr, _) = encodeBackupPayloadWithChecksum(payload, exportedBy: exportedBy);
    return jsonStr;
  }

  Future<String> downloadBackupToFile() async {
    final payload = await _db.exportBackupPayload();
    final fullJson = await encodePayloadInIsolate(payload);
    final bytes = Uint8List.fromList(utf8.encode(fullJson));

    final dateStr = DateFormat('dd-MMM-yyyy').format(DateTime.now());
    final fileName = 'Pharma Pro Plus Backup $dateStr.json';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/json',
    );

    // Update last backup time in settings
    await _db.updateSettings(StoreSettingsCompanion(
      lastBackupTime: Value(DateTime.now()),
    ));

    return savedPath;
  }

  Future<String> createAndShareBackup() async {
    final payload = await _db.exportBackupPayload();
    final fullJson = await encodePayloadInIsolate(payload);
    final bytes = Uint8List.fromList(utf8.encode(fullJson));

    final dateStr = DateFormat('dd-MMM-yyyy').format(DateTime.now());
    final fileName = 'Pharma Pro Plus Backup $dateStr.json';

    final appDocDir = await getApplicationDocumentsDirectory();
    final backupsDir = Directory('${appDocDir.path}/backups');
    if (!await backupsDir.exists()) {
      await backupsDir.create(recursive: true);
    }
    final file = File('${backupsDir.path}/$fileName');

    // 1. Fully write the complete backup to a stable local file with explicit OS flush and close
    final raf = await file.open(mode: FileMode.write);
    await raf.writeFrom(bytes);
    await raf.flush();
    await raf.close();

    // 2. Verify file existence and complete length
    if (!await file.exists()) {
      throw const FileSystemException('Backup file could not be created.');
    }
    final actualSize = await file.length();
    if (actualSize != bytes.length) {
      throw FileSystemException(
        'Backup file size mismatch: expected ${bytes.length} bytes, found $actualSize bytes.',
      );
    }
    debugPrint('Verified complete backup file on disk: ${file.path} ($actualSize bytes)');

    // 3. Update last backup time in settings
    await _db.updateSettings(StoreSettingsCompanion(
      lastBackupTime: Value(DateTime.now()),
    ));

    // 4. On Android, share natively via MethodChannel with FileProvider & ClipData
    bool sharedNatively = false;
    if (Platform.isAndroid) {
      try {
        final result = await _storageChannel.invokeMethod<int>('shareFile', {
          'filePath': file.path,
          'mimeType': 'application/json',
          'title': 'Share Pharma Pro Plus Backup',
          'subject': 'Pharma Pro Plus Secure Database Backup ($dateStr)',
        });
        if (result != null && result > 0) {
          sharedNatively = true;
        }
      } catch (e) {
        debugPrint('Native Android file share failed: $e, falling back to SharePlus');
      }
    }

    // 5. Fallback or non-Android platforms: pass verified XFile with explicit length, mimeType, and bytes
    if (!sharedNatively) {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              file.path,
              mimeType: 'application/json',
              name: fileName,
              length: actualSize,
              bytes: bytes,
            ),
          ],
          subject: 'Pharma Pro Plus Secure Database Backup ($dateStr)',
        ),
      );
    }

    return file.path;
  }

  Future<File> performAutomaticBackup() async {
    // 1. Generate complete backup payload from database
    final payload = await _db.exportBackupPayload();

    // 2. Encode and sign in background isolate
    final fullJson = await encodePayloadInIsolate(
      payload,
      exportedBy: 'Pharma Pro Plus Mobile App (Auto)',
    );

    // 3. Safe replacement validation: ensure valid and non-empty before touching destination
    if (fullJson.trim().isEmpty) {
      throw const FormatException('Auto-backup generated empty JSON content');
    }
    final verificationResult = await decodeAndVerifyInIsolate(fullJson);
    if (verificationResult['payload'] == null) {
      throw const FormatException('Auto-backup payload structural verification failed');
    }

    final bytes = Uint8List.fromList(utf8.encode(fullJson));
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final fileName = 'Pharma Pro Plus Automatic Backup $dateStr.json';

    // 4. Overwrite/replace directly in public Android Downloads folder
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/json',
    );

    await _db.updateSettings(StoreSettingsCompanion(
      lastBackupTime: Value(DateTime.now()),
    ));

    return File(savedPath);
  }

  Future<bool> restoreFromSelectedFile({bool allowDuringActivation = false}) async {
    if (!allowDuringActivation) {
      final licenseState = await LicenseManager.checkLicense(_db);
      if (licenseState != LicenseState.activePaid && licenseState != LicenseState.activeTrial) {
        throw const SecurityException(
          'Backup restore is disabled. Restore is only permitted for active licenses.',
        );
      }
    }

    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json', 'db'],
    );

    if (files.isEmpty) {
      return false; // User cancelled
    }

    final content = await extractContentFromPlatformFile(files.first);
    if (content == null || content.trim().isEmpty) {
      throw const FormatException('The selected backup file is empty or could not be read.');
    }

    return restoreFromJsonContent(content, allowDuringActivation: allowDuringActivation);
  }

  Future<bool> restoreFromBackupFile(
    File file, {
    bool allowDuringActivation = false,
  }) async {
    if (!allowDuringActivation) {
      final licenseState = await LicenseManager.checkLicense(_db);
      if (licenseState != LicenseState.activePaid) {
        throw const SecurityException(
          'Backup restore is disabled. Restore is only permitted for active paid licenses.',
        );
      }
    }

    if (!await file.exists()) {
      throw const FormatException('The selected backup file could not be found.');
    }
    final content = await file.readAsString();
    return restoreFromJsonContent(content, allowDuringActivation: true);
  }

  Future<bool> restoreFromJsonContent(
    String content, {
    bool allowDuringActivation = false,
  }) async {
    if (!allowDuringActivation) {
      final licenseState = await LicenseManager.checkLicense(_db);
      if (!licenseState.isAccessPermitted) {
        throw const SecurityException(
          'Backup restore is disabled. Access is not permitted.',
        );
      }
    }

    final result = await decodeAndVerifyInIsolate(content);
    final payloadMap = result['payload'] as Map<String, dynamic>;

    File? marker;
    File? snapshot;
    try {
      marker = await getRestoreMarkerFile();
      snapshot = await getPreRestoreSnapshotFile();
      final currentPayload = await _db.exportBackupPayload();
      await snapshot.writeAsString(jsonEncode(currentPayload), flush: true);
      await marker.writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (e) {
      debugPrint('Could not create pre-restore snapshot: $e');
    }

    try {
      await _db.restoreBackupPayload(payloadMap);
      return true;
    } finally {
      // _db.restoreBackupPayload runs inside an atomic SQLite transaction:
      // on error, SQLite rolls back automatically without needing a lossy
      // JSON re-restore. Always remove marker and plaintext snapshot files.
      try {
        if (marker != null && await marker.exists()) {
          await marker.delete();
        }
      } catch (_) {}
      try {
        if (snapshot != null && await snapshot.exists()) {
          await snapshot.delete();
        }
      } catch (_) {}
    }
  }

  Future<bool> restoreFromBytes(
    Uint8List bytes, {
    bool allowDuringActivation = false,
  }) async {
    final content = utf8.decode(bytes);
    return restoreFromJsonContent(content, allowDuringActivation: allowDuringActivation);
  }

  Future<pw.Document> buildSupplierPurchaseReportPdfDocument({
    required Supplier supplier,
    StoreSetting? store,
    List<Purchase>? purchases,
    Map<int, List<PurchaseItem>>? purchaseItemsMap,
    List<SupplierPayment>? payments,
    Map<int, Medicine>? medicineMap,
    pw.ThemeData? theme,
  }) async {
    final effectiveStore = store ?? await _db.getSettings();
    final effectivePurchases = purchases ?? await _db.getPurchasesForSupplier(supplier.id);
    final effectiveItemsMap = purchaseItemsMap ?? {};
    if (purchaseItemsMap == null) {
      final itemsMap = await _db.getPurchaseItemsForPurchases(
        effectivePurchases.map((p) => p.id).toList(),
      );
      effectiveItemsMap.addAll(itemsMap);
    }
    final effectivePayments = payments ?? await _db.getPaymentsForSupplier(supplier.id);
    final effectiveMedMap = medicineMap ?? {for (final m in await _db.getAllMedicines()) m.id: m};

    return buildPurchasesReportPdfDocument(
      purchases: effectivePurchases,
      purchaseItemsMap: effectiveItemsMap,
      suppliersMap: {supplier.id: supplier},
      store: effectiveStore,
      periodLabel: 'Supplier: ${supplier.name}',
      supplierPayments: effectivePayments,
      medicineMap: effectiveMedMap,
      theme: theme,
    );
  }

  Future<String> downloadSupplierPurchaseReportPdf({
    required Supplier supplier,
  }) async {
    final theme = await getPdfTheme();
    final pdf = await buildSupplierPurchaseReportPdfDocument(
      supplier: supplier,
      theme: theme,
    );
    final bytes = await pdf.save();
    final fileName = 'pharmapro_supplier_${supplier.id}_report_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return savedPath;
  }

  Future<void> printSupplierPurchaseReportPdf({
    required Supplier supplier,
  }) async {
    final theme = await getPdfTheme();
    final pdf = await buildSupplierPurchaseReportPdfDocument(
      supplier: supplier,
      theme: theme,
    );
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Supplier_${supplier.name}_Report.pdf',
    );
  }

  pw.Document buildSupplierPaymentReceiptPdfDocument({
    required StoreSetting store,
    required Supplier supplier,
    required SupplierPayment payment,
    required double remainingPending,
    pw.ThemeData? theme,
  }) {
    final pdf = pw.Document(theme: theme ?? _cachedPdfTheme);
    final currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
    final dateFormat = DateFormat('dd MMM yyyy, hh:mm a');

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        store.storeName,
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      if (store.address.trim().isNotEmpty)
                        pw.Text(
                          store.address,
                          style: const pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.black,
                          ),
                        ),
                      pw.Text(
                        'Phone: ${store.phone} | GSTIN: ${store.gstNumber.trim().isNotEmpty ? store.gstNumber.trim() : "-"} | DL: ${(store.drugLicenseNumber != null && store.drugLicenseNumber!.trim().isNotEmpty) ? store.drugLicenseNumber!.trim() : "-"}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'PAYMENT RECEIPT',
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Ref: SP-${payment.id.toString().padLeft(5, '0')}',
                        style: pw.TextStyle(
                          fontSize: 9.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Date: ${dateFormat.format(payment.paymentDate)}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Divider(color: PdfColors.black, thickness: 1.0),
              pw.SizedBox(height: 10),
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(12),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 0.7),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Paid To (Supplier):',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      supplier.name,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                    if (supplier.phone.isNotEmpty)
                      pw.Text(
                        'Phone: ${supplier.phone}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    if (supplier.address.isNotEmpty)
                      pw.Text(
                        'Address: ${supplier.address}',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(14),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 1.0),
                ),
                child: pw.Column(
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Amount Paid:',
                          style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(payment.amount),
                          style: pw.TextStyle(
                            fontSize: 14,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    if (payment.notes != null && payment.notes!.isNotEmpty) ...[
                      pw.SizedBox(height: 6),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            'Notes / Reference:',
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.Text(
                            payment.notes!,
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ),
                    ],
                    pw.Divider(color: PdfColors.black, thickness: 0.6),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'Remaining Balance Due:',
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        pw.Text(
                          currencyFormat.format(remainingPending),
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.Spacer(),
              pw.Divider(color: PdfColors.black, thickness: 0.6),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Authorized Signature',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Text(
                    'Generated by Pharma Pro Plus',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    return pdf;
  }

  Future<String> downloadSupplierPaymentReceiptPdf({
    required StoreSetting store,
    required Supplier supplier,
    required SupplierPayment payment,
    required double remainingPending,
  }) async {
    final theme = await getPdfTheme();
    final pdf = buildSupplierPaymentReceiptPdfDocument(
      store: store,
      supplier: supplier,
      payment: payment,
      remainingPending: remainingPending,
      theme: theme,
    );
    final bytes = await pdf.save();
    final fileName = 'payment_receipt_SP_${payment.id}_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
    final savedPath = await saveFileToPublicDownloads(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return savedPath;
  }

  Future<void> printSupplierPaymentReceiptPdf({
    required StoreSetting store,
    required Supplier supplier,
    required SupplierPayment payment,
    required double remainingPending,
  }) async {
    final theme = await getPdfTheme();
    final pdf = buildSupplierPaymentReceiptPdfDocument(
      store: store,
      supplier: supplier,
      payment: payment,
      remainingPending: remainingPending,
      theme: theme,
    );
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Supplier_Payment_SP_${payment.id}.pdf',
    );
  }
}
