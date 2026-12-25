import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/backup_export_service.dart';
import 'package:pharmacy_pro/core/services/pending_ai_invoice_session_store.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';
import 'package:pharmacy_pro/features/reports/reports_screen.dart';

class _MockPathProviderPlatform extends PathProviderPlatform {
  final Directory tempDir;
  _MockPathProviderPlatform(this.tempDir);

  @override
  Future<String?> getApplicationSupportPath() async => tempDir.path;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempDir.path;
  @override
  Future<String?> getTemporaryPath() async => tempDir.path;
  @override
  Future<String?> getDownloadsPath() async => tempDir.path;
}

/// Extracts all ASCII text across raw and FlateDecode-compressed PDF streams
/// so tests can verify page count, medicine names, and zero color fill ops.
String _extractPdfStreamAscii(Uint8List pdfBytes) {
  final rawLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
  final buffer = StringBuffer()..write(rawLatin1);
  final streamRegex = RegExp(r'stream\r?\n([\s\S]*?)\r?\nendstream');
  for (final match in streamRegex.allMatches(rawLatin1)) {
    final slice = match.group(1);
    if (slice == null) continue;
    final rawStreamBytes = latin1.encode(slice);
    try {
      final decoded = zlib.decode(rawStreamBytes);
      buffer.write('\n');
      buffer.write(latin1.decode(decoded, allowInvalid: true));
    } catch (_) {
      // Uncompressed stream; already included in rawLatin1
    }
  }
  return buffer.toString();
}

int _countPdfPages(Uint8List pdfBytes) {
  final rawLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
  return RegExp(r'/Type\s*/Page\b').allMatches(rawLatin1).length;
}

/// Asserts that all PDF color operators (`r g b rg` / `r g b RG`) in decompressed
/// streams are pure black (`0 0 0`) or pure white (`1 1 1`) — no teal/green/grey fills.
void _expectPureBlackAndWhitePdf(Uint8List pdfBytes) {
  final content = _extractPdfStreamAscii(pdfBytes);
  final colorOpRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+(rg|RG)\b',
  );
  for (final m in colorOpRegex.allMatches(content)) {
    final r = double.parse(m.group(1)!);
    final g = double.parse(m.group(2)!);
    final b = double.parse(m.group(3)!);
    final isPureBlack = r < 0.01 && g < 0.01 && b < 0.01;
    final isPureWhite = r > 0.99 && g > 0.99 && b > 0.99;
    expect(
      isPureBlack || isPureWhite,
      isTrue,
      reason:
          'Found non-B&W PDF color operator "${m.group(0)}" — all PDFs must use plain black-and-white ink-saving formatting.',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempDir;
  late AppDatabase db;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('pharmapro_bw_pdfs_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(tempDir);
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Final Release Adjustments Verification', () {
    test('First-install default pharmacy name is Pharma Pro Plus', () async {
      final settings = await db.getSettings();
      expect(settings.storeName, equals('Pharma Pro Plus'));
    });

    testWidgets(
      'ReceiptReviewScreen Discard button prompts confirmation before discarding session',
      (WidgetTester tester) async {
        final supId = await tester.runAsync(
          () => db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Apollo Distributors',
              phone: '9876543210',
              address: 'Hyderabad',
            ),
          ),
        );
        final sup = await tester.runAsync(
          () => (db.select(
            db.suppliers,
          )..where((t) => t.id.equals(supId!))).getSingle(),
        );

        final stagedMedId = await tester.runAsync(
          () => db.addMedicineWithInitialStock(
            name: 'Temp Staged Med',
            placement: '',
            soldAs: 'sheets',
            unitsPerSheet: 10,
            sellingPrice: 10.0,
            minStockThreshold: 10.0,
            initialQuantity: 0.0,
          ),
        );

        final extractedItem = ReceiptExtractedItem(
          id: 'ai_discard_1',
          rawLine: 'DOLO 650',
          extractedName: 'Dolo 650',
          sheets: 4,
          unitsPerSheet: 15,
          batchNumber: 'DL99',
          sheetRate: 25.0,
          unitRate: 25.0 / 15,
          hsnCode: '30049069',
          gstPercentage: 5.0,
        );

        final now = DateTime.now();
        await tester.runAsync(
          () => PendingAiInvoiceSessionStore.upsertSession(
            db,
            PendingAiInvoiceSession(
              sessionId: 'sess_discard_1',
              supplierId: supId!,
              supplierName: sup!.name,
              sourceTitle: 'Invoice.pdf',
              createdAt: now,
              updatedAt: now,
              serializedItems: [
                PendingAiInvoiceSessionStore.serializeItem(extractedItem),
              ],
              stagedMedicineIds: [stagedMedId!],
            ),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: SupplierSummary(
                  supplier: sup!,
                  totalPurchased: 0,
                  amountPaid: 0,
                  amountOwed: 0,
                  purchaseCount: 0,
                ),
                initialItems: [extractedItem],
                sourceTitle: 'Invoice.pdf',
                sessionId: 'sess_discard_1',
                initialStagedMedicineIds: [stagedMedId!],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Discard in AppBar
        await tester.tap(find.byKey(const Key('btn_discard_review_session')));
        await tester.pumpAndSettle();

        // Confirmation dialog appears
        expect(find.text('Discard Session?'), findsOneWidget);

        // Tapping Cancel keeps session & staged medicine intact
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        final sessionsAfterCancel = await tester.runAsync(
          () => PendingAiInvoiceSessionStore.loadSessions(db),
        );
        expect(sessionsAfterCancel, isNotEmpty);
        final medsAfterCancel = await tester.runAsync(
          () => db.getAllMedicines(),
        );
        expect(medsAfterCancel, hasLength(1));

        // Tap Discard again and confirm removal
        await tester.tap(find.byKey(const Key('btn_discard_review_session')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('btn_confirm_discard_review_session')),
        );
        await tester.pumpAndSettle();

        final sessionsAfterDiscard = await tester.runAsync(
          () => PendingAiInvoiceSessionStore.loadSessions(db),
        );
        expect(sessionsAfterDiscard, isEmpty);
        final medsAfterDiscard = await tester.runAsync(
          () => db.getAllMedicines(),
        );
        expect(medsAfterDiscard, isEmpty);
      },
    );

    test(
      'Big purchase (60 items) & big sale (40 items) paginate across multiple pages with medicine names in pure B&W PDFs',
      () async {
        final store = await db.getSettings();
        final service = BackupExportService(db);
        final theme = pw.ThemeData.base();

        final supId = await db.into(db.suppliers).insert(
          SuppliersCompanion.insert(
            name: 'Medline Mega Agency',
            phone: '9876543210',
            address: 'Hyderabad',
          ),
        );
        final supplier = await (db.select(
          db.suppliers,
        )..where((t) => t.id.equals(supId))).getSingle();

        final purchaseId = await db.into(db.purchases).insert(
          PurchasesCompanion.insert(
            supplierId: supId,
            invoiceNumber: 'PO-BIG-60',
            totalAmount: 18000.0,
            amountPaid: 10000.0,
            amountOwed: 8000.0,
            purchaseDate: drift.Value(DateTime.now()),
          ),
        );
        final purchase = await (db.select(
          db.purchases,
        )..where((t) => t.id.equals(purchaseId))).getSingle();

        final purchaseItemsWithMed = <PurchaseItemWithMedicine>[];
        final medsMap = <int, Medicine>{};
        for (int i = 1; i <= 60; i++) {
          final medId = await db.addMedicineWithInitialStock(
            name: 'BulkMed-$i',
            strength: '500mg',
            hsnCode: '30049099',
            gstPercentage: 5.0,
            placement: 'Rack A1',
            soldAs: 'sheets',
            unitsPerSheet: 10,
            sellingPrice: 5.0,
            minStockThreshold: 10.0,
            initialQuantity: 0.0,
          );
          final med = await (db.select(
            db.medicines,
          )..where((t) => t.id.equals(medId))).getSingle();
          medsMap[medId] = med;

          final itemId = await db.into(db.purchaseItems).insert(
            PurchaseItemsCompanion.insert(
              purchaseId: purchaseId,
              medicineId: medId,
              batchNumber: 'B$i',
              expiryDate: DateTime(2028, 12, 1),
              quantity: 100,
              purchasePrice: 3.0,
              totalAmount: 300.0,
            ),
          );
          final pItem = await (db.select(
            db.purchaseItems,
          )..where((t) => t.id.equals(itemId))).getSingle();
          purchaseItemsWithMed.add((item: pItem, medicine: med));
        }

        final fetchedPurchaseItems = await db.getPurchaseItemsForPurchases([
          purchaseId,
        ]);
        expect(fetchedPurchaseItems[purchaseId]?.length, equals(60));

        // 1. Big Individual Purchase Order Receipt PDF (MultiPage, B&W)
        final poPdf = service.buildPurchaseReceiptPdfDocument(
          store: store,
          supplier: supplier,
          purchase: purchase,
          items: purchaseItemsWithMed,
          pageFormat: PdfPageFormat.a4,
          theme: theme,
        );
        final poBytes = await poPdf.save();
        expect(_countPdfPages(poBytes), greaterThan(1));
        _expectPureBlackAndWhitePdf(poBytes);
        final poText = _extractPdfStreamAscii(poBytes);
        expect(poText, contains('BulkMed-1'));
        expect(poText, contains('BulkMed-60'));
        expect(poText, contains('Pharma'));
        expect(poText, contains('Pro'));
        expect(poText, contains('Plus'));

        // 2. Big Purchases Report PDF (MultiPage, B&W, includes Medicine column)
        final purchaseReportPdf = service.buildPurchasesReportPdfDocument(
          purchases: [purchase],
          purchaseItemsMap: fetchedPurchaseItems,
          suppliersMap: {supId: supplier},
          store: store,
          periodLabel: '01 Jan 2026 - 31 Dec 2026',
          medicineMap: medsMap,
          theme: theme,
        );
        final purchaseReportBytes = await purchaseReportPdf.save();
        expect(_countPdfPages(purchaseReportBytes), greaterThan(1));
        _expectPureBlackAndWhitePdf(purchaseReportBytes);
        final prText = _extractPdfStreamAscii(purchaseReportBytes);
        expect(prText, contains('BulkMed-1'));
        expect(prText, contains('BulkMed-60'));

        // 3. Big Sale Receipt (40 items) + Big Sales Report + Supplier Payment Receipt
        final saleId = await db.into(db.sales).insert(
          SalesCompanion.insert(
            invoiceNumber: 'INV-BIG-40',
            subtotal: 4000.0,
            taxAmount: const drift.Value(200.0),
            grandTotal: 4200.0,
            patientName: const drift.Value('Rajesh'),
          ),
        );
        final sale = await (db.select(
          db.sales,
        )..where((t) => t.id.equals(saleId))).getSingle();
        final saleItemsList = <SaleItem>[];
        for (int i = 1; i <= 40; i++) {
          final med = medsMap.values.elementAt(i - 1);
          final siId = await db.into(db.saleItems).insert(
            SaleItemsCompanion.insert(
              saleId: saleId,
              medicineId: med.id,
              medicineName: med.name,
              strength: med.strength,
              quantitySold: 5.0,
              unitType: 'units',
              unitPrice: 20.0,
              subtotal: 100.0,
              total: 100.0,
            ),
          );
          final si = await (db.select(
            db.saleItems,
          )..where((t) => t.id.equals(siId))).getSingle();
          saleItemsList.add(si);
        }

        final saleReceiptPdf = service.buildSaleReceiptPdfDocument(
          store: store,
          sale: sale,
          items: saleItemsList,
          medicineMap: medsMap,
          pageFormat: PdfPageFormat.a4,
          theme: theme,
        );
        final saleReceiptBytes = await saleReceiptPdf.save();
        expect(_countPdfPages(saleReceiptBytes), greaterThan(1));
        _expectPureBlackAndWhitePdf(saleReceiptBytes);

        final salesReportPdf = service.buildSalesReportPdfDocument(
          sales: [sale],
          saleItemsMap: await db.getSaleItemsForSales([saleId]),
          store: store,
          periodLabel: '01 Jan 2026 - 31 Dec 2026',
          medicineMap: medsMap,
          theme: theme,
        );
        final salesReportBytes = await salesReportPdf.save();
        _expectPureBlackAndWhitePdf(salesReportBytes);

        final spId = await db.into(db.supplierPayments).insert(
          SupplierPaymentsCompanion.insert(
            supplierId: supId,
            supplierName: supplier.name,
            amount: 5000.0,
          ),
        );
        final sp = await (db.select(
          db.supplierPayments,
        )..where((t) => t.id.equals(spId))).getSingle();
        final spPdf = service.buildSupplierPaymentReceiptPdfDocument(
          store: store,
          supplier: supplier,
          payment: sp,
          remainingPending: 3000.0,
          theme: theme,
        );
        _expectPureBlackAndWhitePdf(await spPdf.save());
      },
    );

    testWidgets(
      'ReportsScreen exposes Time-Frame PDF Report downloads and opens time-frame dialog',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(home: ReportsScreen()),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.text('Backup Data'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();

        final salesBtn = find.byKey(
          const Key('btn_download_timeframe_sales_report'),
        );
        final purchaseBtn = find.byKey(
          const Key('btn_download_timeframe_purchase_report'),
        );
        final scrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ).last;
        await tester.scrollUntilVisible(salesBtn, 200, scrollable: scrollable);
        expect(salesBtn, findsOneWidget);
        await tester.scrollUntilVisible(
          purchaseBtn,
          200,
          scrollable: scrollable,
        );
        await tester.ensureVisible(purchaseBtn);
        await tester.pump();
        expect(purchaseBtn, findsOneWidget);

        await tester.tap(purchaseBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.text('Select Time Frame — Purchasing Report (PDF)'),
          findsOneWidget,
        );
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Last 7 Days'), findsOneWidget);
        expect(find.text('Last 30 Days'), findsOneWidget);
        expect(find.text('Last 1 Year'), findsOneWidget);
        expect(find.text('Custom Date Range'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
      },
    );
  });
}
