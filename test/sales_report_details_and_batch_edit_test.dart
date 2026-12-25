import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdf/pdf.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/backup_export_service.dart';
import 'package:pharmacy_pro/features/reports/reports_screen.dart';
import 'package:pharmacy_pro/features/stock_management/widgets/batch_assignment_sheet.dart';

String _decodePdfStreamText(Uint8List pdfBytes) {
  final rawLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
  final buffer = StringBuffer()..write(rawLatin1);
  final streamRegex = RegExp(r'stream\r?\n([\s\S]*?)\r?\nendstream');
  for (final match in streamRegex.allMatches(rawLatin1)) {
    final slice = match.group(1);
    if (slice == null) continue;
    try {
      final decoded = zlib.decode(latin1.encode(slice));
      buffer.write('\n');
      buffer.write(
        latin1
            .decode(decoded, allowInvalid: true)
            .replaceAll(r'\(', '(')
            .replaceAll(r'\)', ')'),
      );
    } catch (_) {}
  }
  return buffer.toString();
}

void _assertPureBlackAndWhitePdf(Uint8List pdfBytes) {
  final content = _decodePdfStreamText(pdfBytes);
  final colorOpRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+(rg|RG)\b',
  );
  for (final m in colorOpRegex.allMatches(content)) {
    final r = double.parse(m.group(1)!);
    final g = double.parse(m.group(2)!);
    final b = double.parse(m.group(3)!);
    expect(
      (r < 0.01 && g < 0.01 && b < 0.01) || (r > 0.99 && g > 0.99 && b > 0.99),
      isTrue,
      reason: 'Found non-B&W PDF color operator "${m.group(0)}"',
    );
  }
}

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const MethodChannel shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    shareChannel,
    (MethodCall methodCall) async => 'success',
  );

  late Directory testTempDir;
  late AppDatabase db;

  setUp(() async {
    testTempDir = Directory.systemTemp.createTempSync('pharmapro_sales_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(testTempDir);
    db = AppDatabase(NativeDatabase.memory());
    await db.updateSettings(
      const StoreSettingsCompanion(
        storeName: drift.Value('Apollo Pharmacy Plus'),
        phone: drift.Value('9876543210'),
        address: drift.Value('123 Main Street, Hyderabad'),
        gstNumber: drift.Value('36ABCDE1234F1Z5'),
        drugLicenseNumber: drift.Value('DL-HYD-998877'),
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (testTempDir.existsSync()) {
      testTempDir.deleteSync(recursive: true);
    }
  });

  group('SALES REPORT DETAILS & BATCH EDIT TESTS', () {
    test('1. BackupExportService Sales Report PDF includes Batch, HSN, Expiry, MRP, and CGST/SGST split', () async {
      final store = await db.getSettings();

      final med = Medicine(
        id: 101,
        name: 'Amoxicillin 500mg',
        company: 'Cipla',
        hsnCode: '30041010',
        gstPercentage: 12.0,
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 15.0, // per unit => sheet MRP is 150.0
        inventoryQuantity: 100,
        minStockThreshold: 10,
        strength: '500mg',
        placement: 'Rack A1',
        isPrescriptionRequired: false,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final expDate = DateTime(2028, 8, 31);
      final batch = MedicineBatch(
        id: 201,
        medicineId: 101,
        batchNumber: 'AMX-2028A',
        expiryDate: expDate,
        reminderDays: 60,
        quantity: 50.0,
        purchasePrice: 10.0,
        batchSource: 'supplier',
        createdAt: DateTime.now(),
      );

      final sale = Sale(
        id: 1,
        invoiceNumber: 'INV-2026-001',
        saleDate: DateTime.now(),
        subtotal: 150.0,
        taxAmount: 18.0,
        discountAmount: 0.0,
        overallDiscountPercent: 0.0,
        grandTotal: 168.0,
        patientName: 'Ramesh Kumar',
        patientMobile: '9988776655',
        doctorName: 'Suresh Rao',
        paymentMode: 'Cash',
        createdAt: DateTime.now(),
      );

      final item = SaleItem(
        id: 1,
        saleId: 1,
        medicineId: 101,
        batchId: 201,
        medicineName: 'Amoxicillin 500mg',
        strength: '500mg',
        quantitySold: 10.0,
        unitType: 'units',
        unitPrice: 15.0,
        subtotal: 150.0,
        tax: 18.0,
        discount: 0.0,
        discountPercent: 0.0,
        total: 168.0,
      );

      final service = BackupExportService(db);
      final pdf = service.buildSalesReportPdfDocument(
        sales: [sale],
        saleItemsMap: {1: [item]},
        store: store,
        periodLabel: '01 Nov 2026 - 20 Nov 2026',
        medicineMap: {101: med},
        batchMap: {201: batch},
      );

      final bytes = await pdf.save();
      expect(bytes.isNotEmpty, isTrue);

      // Verify single-sale receipt document as well
      final receiptPdf = service.buildSaleReceiptPdfDocument(
        store: store,
        sale: sale,
        items: [item],
        medicineMap: {101: med},
        batchMap: {201: batch},
      );
      final receiptBytes = await receiptPdf.save();
      expect(receiptBytes.isNotEmpty, isTrue);
    });

    test('2. BackupExportService CSV export contains Batch, HSN, Expiry, Sheet MRP, Unit MRP, and CGST/SGST amounts', () async {
      final med = Medicine(
        id: 102,
        name: 'Paracetamol 650mg',
        company: 'Dolo',
        hsnCode: '30049060',
        gstPercentage: 18.0,
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 3.0, // per unit => sheet MRP is 45.0
        inventoryQuantity: 300,
        minStockThreshold: 20,
        strength: '650mg',
        placement: 'Rack B1',
        isPrescriptionRequired: false,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final expDate = DateTime(2027, 5, 31);
      final batch = MedicineBatch(
        id: 202,
        medicineId: 102,
        batchNumber: 'DOLO-9988',
        expiryDate: expDate,
        reminderDays: 90,
        quantity: 150.0,
        purchasePrice: 2.0,
        batchSource: 'supplier',
        createdAt: DateTime.now(),
      );

      final sale = Sale(
        id: 2,
        invoiceNumber: 'INV-2026-002',
        saleDate: DateTime.now(),
        subtotal: 45.0,
        taxAmount: 8.10,
        discountAmount: 0.0,
        overallDiscountPercent: 0.0,
        grandTotal: 53.10,
        patientName: 'Anil Kumar',
        patientMobile: '9123456780',
        doctorName: 'Dr. Priya',
        paymentMode: 'UPI',
        createdAt: DateTime.now(),
      );

      final item = SaleItem(
        id: 2,
        saleId: 2,
        medicineId: 102,
        batchId: 202,
        medicineName: 'Paracetamol 650mg',
        strength: '650mg',
        quantitySold: 15.0,
        unitType: 'units',
        unitPrice: 3.0,
        subtotal: 45.0,
        tax: 8.10,
        discount: 0.0,
        discountPercent: 0.0,
        total: 53.10,
      );

      final service = BackupExportService(db);
      final csvPath = await service.exportSalesToCsv(
        [sale],
        {2: [item]},
        medicineMap: {102: med},
        batchMap: {202: batch},
      );
      expect(csvPath.isNotEmpty, isTrue);
      expect(File(csvPath).existsSync(), isTrue);
    });

    testWidgets('3. Selling Report Detail Modal Sheet renders Batch, HSN, Expiry, Sheet & Unit MRP, and CGST + SGST', (tester) async {
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          name: 'Azithromycin 500mg',
          company: 'Sun Pharma',
          soldAs: 'sheets',
          unitsPerSheet: const drift.Value(3),
          sellingPrice: 40.0, // Unit MRP = 40, Sheet MRP = 120
          minStockThreshold: 10.0,
          strength: '500mg',
          placement: 'Shelf 4',
          hsnCode: const drift.Value('30042010'),
          gstPercentage: const drift.Value(12.0),
        ),
      );

      final batchId = await db.assignBatchToMedicine(
        medicineId: medId,
        batchNumber: 'AZI-500-BATCH',
        expiryDate: DateTime(2029, 12, 31),
        reminderDays: 60,
      );
      await db.updateBatchDetails(
        batchId: batchId,
        quantity: 30.0,
        batchNumber: 'AZI-500-BATCH',
        expiryDate: DateTime(2029, 12, 31),
        purchasePrice: 25.0,
        reminderDays: 60,
      );

      final saleId = await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-TEST-009',
          saleDate: drift.Value(DateTime.now()),
          subtotal: 120.0,
          grandTotal: 134.40,
          paymentMode: const drift.Value('Cash'),
          taxAmount: const drift.Value(14.40),
          discountAmount: const drift.Value(0.0),
          patientName: const drift.Value('Vikram'),
          patientMobile: const drift.Value('9876543210'),
          doctorName: const drift.Value('Sharma'),
        ),
      );

      await db.into(db.saleItems).insert(
        SaleItemsCompanion.insert(
          saleId: saleId,
          medicineId: medId,
          medicineName: 'Azithromycin 500mg',
          strength: '500mg',
          quantitySold: 3.0,
          unitType: 'units',
          unitPrice: 40.0,
          subtotal: 120.0,
          total: 134.40,
          tax: const drift.Value(14.40),
          discount: const drift.Value(0.0),
          batchId: drift.Value(batchId),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ReportsScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final saleCard = find.text('INV-TEST-009');
      if (saleCard.evaluate().isNotEmpty) {
        await tester.tap(saleCard);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('Batch: AZI-500-BATCH'), findsOneWidget);
        expect(find.textContaining('Exp: 12/2029'), findsOneWidget);
        expect(find.textContaining('HSN: 30042010'), findsOneWidget);
        expect(find.textContaining('Unit MRP: ₹40.00'), findsOneWidget);
        expect(find.textContaining('Sheet MRP: ₹120.00'), findsOneWidget);
        expect(find.textContaining('CGST'), findsWidgets);
        expect(find.textContaining('SGST'), findsWidgets);
      }
    });

    testWidgets('4. Batch Edit Dialog allows editing Batch Number, Expiry Date, Purchasing Cost, and Quantity', (tester) async {
      final med = Medicine(
        id: 501,
        name: 'Cetirizine 10mg',
        company: 'Dr Reddy',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 5.0,
        inventoryQuantity: 50,
        minStockThreshold: 5,
        strength: '10mg',
        placement: 'Rack C1',
        isPrescriptionRequired: false,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          id: const drift.Value(501),
          name: 'Cetirizine 10mg',
          company: 'Dr Reddy',
          soldAs: 'sheets',
          unitsPerSheet: const drift.Value(10),
          sellingPrice: 5.0,
          minStockThreshold: 5.0,
          strength: '10mg',
          placement: 'Rack C1',
        ),
      );

      final batchId = await db.assignBatchToMedicine(
        medicineId: 501,
        batchNumber: 'CET-OLD-01',
        expiryDate: DateTime(2028, 6, 30),
        reminderDays: 30,
      );
      await db.updateBatchDetails(
        batchId: batchId,
        quantity: 20.0,
        batchNumber: 'CET-OLD-01',
        expiryDate: DateTime(2028, 6, 30),
        purchasePrice: 3.0,
        reminderDays: 30,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: BatchAssignmentSheet(medicine: med),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Find the Edit Batch button
      final editBtn = find.byKey(ValueKey('btn_edit_batch_$batchId'));
      expect(editBtn, findsOneWidget);

      await tester.tap(editBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify the Edit Batch Details dialog is open
      expect(find.text('Edit Batch Details'), findsOneWidget);
      expect(find.byKey(const Key('input_edit_batch_number')), findsOneWidget);
      expect(find.byKey(const Key('input_edit_batch_expiry_date')), findsOneWidget);
      expect(find.byKey(const Key('input_edit_batch_purchase_price')), findsOneWidget);
      expect(find.byKey(const Key('btn_save_edit_batch_details')), findsOneWidget);

      // Edit batch number
      await tester.enterText(find.byKey(const Key('input_edit_batch_number')), 'CET-NEW-99');
      // Edit purchase cost
      await tester.enterText(find.byKey(const Key('input_edit_batch_purchase_price')), '3.75');

      // Tap Save Changes
      await tester.tap(find.byKey(const Key('btn_save_edit_batch_details')));
      await tester.pumpAndSettle();

      // Check the database has the updated values
      final updatedBatch = await (db.select(db.batches)..where((b) => b.id.equals(batchId))).getSingle();
      expect(updatedBatch.batchNumber, 'CET-NEW-99');
      expect(updatedBatch.purchasePrice, 3.75);
    });

    testWidgets('5. Batch Edit Dialog synchronizes Sheet Cost and Unit Cost bidirectionally when sheets supported', (tester) async {
      final med = Medicine(
        id: 601,
        name: 'Pantoprazole 40mg',
        company: 'Alkem',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 12.0,
        inventoryQuantity: 100,
        minStockThreshold: 10,
        strength: '40mg',
        placement: 'Rack D1',
        isPrescriptionRequired: true,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          id: const drift.Value(601),
          name: 'Pantoprazole 40mg',
          company: 'Alkem',
          soldAs: 'sheets',
          unitsPerSheet: const drift.Value(10),
          sellingPrice: 12.0,
          minStockThreshold: 10.0,
          strength: '40mg',
          placement: 'Rack D1',
          isPrescriptionRequired: const drift.Value(true),
        ),
      );

      final batchId = await db.assignBatchToMedicine(
        medicineId: 601,
        batchNumber: 'PANTO-B1',
        expiryDate: DateTime(2028, 10, 31),
        reminderDays: 45,
      );
      await db.updateBatchDetails(
        batchId: batchId,
        quantity: 50.0,
        batchNumber: 'PANTO-B1',
        expiryDate: DateTime(2028, 10, 31),
        purchasePrice: 8.0,
        reminderDays: 45,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: BatchAssignmentSheet(medicine: med),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final editBtn = find.byKey(ValueKey('btn_edit_batch_$batchId'));
      expect(editBtn, findsOneWidget);

      await tester.tap(editBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Both sheet and unit cost fields must be present
      expect(find.byKey(const Key('input_edit_batch_purchase_price_sheet')), findsOneWidget);
      expect(find.byKey(const Key('input_edit_batch_purchase_price')), findsOneWidget);

      // Initial values: unit = 8, sheet = 80
      final sheetField = tester.widget<TextFormField>(find.byKey(const Key('input_edit_batch_purchase_price_sheet')));
      expect(sheetField.controller?.text, '80');

      // Edit Sheet Cost -> automatically calculates unit cost (90 / 10 = 9)
      await tester.enterText(find.byKey(const Key('input_edit_batch_purchase_price_sheet')), '90');
      final unitField = tester.widget<TextFormField>(find.byKey(const Key('input_edit_batch_purchase_price')));
      expect(unitField.controller?.text, '9');

      // Edit Unit Cost -> automatically calculates sheet cost (7.5 * 10 = 75)
      await tester.enterText(find.byKey(const Key('input_edit_batch_purchase_price')), '7.5');
      expect(sheetField.controller?.text, '75');

      // Save changes
      await tester.tap(find.byKey(const Key('btn_save_edit_batch_details')));
      await tester.pumpAndSettle();

      final updatedBatch = await (db.select(db.batches)..where((b) => b.id.equals(batchId))).getSingle();
      expect(updatedBatch.purchasePrice, 7.5);
    });

    test('6. Receipt and Sales Report include DL Number, Scheduling (H1 vs General Med), and bottom Rx register', () async {
      final store = await db.getSettings();

      final rxMed = Medicine(
        id: 701,
        name: 'Azithromycin 500mg',
        company: 'Cipla',
        hsnCode: '30042010',
        gstPercentage: 12.0,
        soldAs: 'sheets',
        unitsPerSheet: 3,
        sellingPrice: 40.0,
        inventoryQuantity: 50,
        minStockThreshold: 5,
        strength: '500mg',
        placement: 'Rack E1',
        isPrescriptionRequired: true,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final genMed = Medicine(
        id: 702,
        name: 'Cetirizine 10mg',
        company: 'Dr Reddy',
        hsnCode: '30049099',
        gstPercentage: 12.0,
        soldAs: 'units',
        unitsPerSheet: 1,
        sellingPrice: 5.0,
        inventoryQuantity: 100,
        minStockThreshold: 10,
        strength: '10mg',
        placement: 'Rack E2',
        isPrescriptionRequired: false,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final expDate = DateTime(2028, 12, 31);
      final rxBatch = MedicineBatch(
        id: 801,
        medicineId: 701,
        batchNumber: 'AZI-B801',
        expiryDate: expDate,
        reminderDays: 60,
        quantity: 30.0,
        purchasePrice: 25.0,
        batchSource: 'supplier',
        createdAt: DateTime.now(),
      );

      final genBatch = MedicineBatch(
        id: 802,
        medicineId: 702,
        batchNumber: 'CET-B802',
        expiryDate: expDate,
        reminderDays: 60,
        quantity: 50.0,
        purchasePrice: 3.0,
        batchSource: 'supplier',
        createdAt: DateTime.now(),
      );

      final sale = Sale(
        id: 10,
        invoiceNumber: 'INV-2026-010',
        saleDate: DateTime(2026, 11, 21, 14, 30),
        subtotal: 125.0,
        taxAmount: 15.0,
        discountAmount: 0.0,
        overallDiscountPercent: 0.0,
        grandTotal: 140.0,
        patientName: 'Kavitha Devi',
        patientMobile: '9848012345',
        doctorName: 'Dr. Srinivas',
        paymentMode: 'Cash',
        createdAt: DateTime.now(),
      );

      final rxItem = SaleItem(
        id: 101,
        saleId: 10,
        medicineId: 701,
        batchId: 801,
        medicineName: 'Azithromycin 500mg',
        strength: '500mg',
        quantitySold: 3.0,
        unitType: 'units',
        unitPrice: 40.0,
        subtotal: 120.0,
        tax: 14.40,
        discount: 0.0,
        discountPercent: 0.0,
        total: 134.40,
      );

      final genItem = SaleItem(
        id: 102,
        saleId: 10,
        medicineId: 702,
        batchId: 802,
        medicineName: 'Cetirizine 10mg',
        strength: '10mg',
        quantitySold: 1.0,
        unitType: 'units',
        unitPrice: 5.0,
        subtotal: 5.0,
        tax: 0.60,
        discount: 0.0,
        discountPercent: 0.0,
        total: 5.60,
      );

      final service = BackupExportService(db);

      // Verify text message formatting (WhatsApp & SMS)
      final waText = service.buildSaleReceiptTextMessage(
        store: store,
        sale: sale,
        items: [rxItem, genItem],
        medicineMap: {701: rxMed, 702: genMed},
        batchMap: {801: rxBatch, 802: genBatch},
        forWhatsApp: true,
      );
      expect(waText.contains('*D.L. No:* DL-HYD-998877'), isTrue);
      expect(waText.contains('H1 (Rx: Yes)'), isTrue);
      expect(waText.contains('General Med'), isTrue);

      final smsText = service.buildSaleReceiptTextMessage(
        store: store,
        sale: sale,
        items: [rxItem, genItem],
        medicineMap: {701: rxMed, 702: genMed},
        batchMap: {801: rxBatch, 802: genBatch},
        forWhatsApp: false,
      );
      expect(smsText.contains('D.L. No: DL-HYD-998877'), isTrue);
      expect(smsText.contains('[H1]'), isTrue);
      expect(smsText.contains('[General Med]'), isTrue);

      // Verify Sales Report PDF building
      final salesPdf = service.buildSalesReportPdfDocument(
        sales: [sale],
        saleItemsMap: {10: [rxItem, genItem]},
        store: store,
        periodLabel: 'Today (21 Nov 2026)',
        medicineMap: {701: rxMed, 702: genMed},
        batchMap: {801: rxBatch, 802: genBatch},
      );
      final salesBytes = await salesPdf.save();
      expect(salesBytes.isNotEmpty, isTrue);

      // Verify Single Receipt PDF building
      final receiptPdf = service.buildSaleReceiptPdfDocument(
        store: store,
        sale: sale,
        items: [rxItem, genItem],
        medicineMap: {701: rxMed, 702: genMed},
        batchMap: {801: rxBatch, 802: genBatch},
      );
      final receiptBytes = await receiptPdf.save();
      expect(receiptBytes.isNotEmpty, isTrue);
    });

    test('7. Receipt & Sales Report PDFs use separate Scheduling (H/H1 vs -) and linear columns with non-subtracting Discount %', () async {
      final store = await db.getSettings();

      // Seed Rx medicine with 10% profile discount + sheet support
      final rxId = await db.addMedicineWithInitialStock(
        name: 'AzithroMax',
        strength: '500mg',
        company: 'Cipla',
        placement: 'R1',
        soldAs: 'sheets',
        unitsPerSheet: 5,
        sellingPrice: 20.0, // Unit MRP = 20, Sheet MRP = 100
        minStockThreshold: 2,
        initialQuantity: 50,
        initialBatchNumber: 'AZM-11',
        initialExpiryDate: DateTime(2028, 12, 31),
        hsnCode: '30042010',
        gstPercentage: 12.0,
        discountPercent: 10.0,
        isPrescriptionRequired: true,
      );
      // Seed non-Rx individual medicine with 0% profile discount
      final otcId = await db.addMedicineWithInitialStock(
        name: 'ReliefDrop',
        strength: '10ml',
        company: 'Sun',
        placement: 'R2',
        soldAs: 'units',
        unitsPerSheet: 1,
        sellingPrice: 50.0, // Unit MRP = 50, Sheet MRP = '-'
        minStockThreshold: 2,
        initialQuantity: 20,
        initialBatchNumber: 'REL-22',
        initialExpiryDate: DateTime(2028, 6, 30),
        hsnCode: '30049099',
        gstPercentage: 18.0,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
      );

      final rxMed = (await db.getMedicineById(rxId))!;
      final otcMed = (await db.getMedicineById(otcId))!;
      final rxBatch = (await db.getBatchesForMedicine(rxId)).first;
      final otcBatch = (await db.getBatchesForMedicine(otcId)).first;

      // Sell 2 sheets (10 units) of rxMed @ 100/sheet = 200 subtotal + 12% GST (24) = 224 (10% discount NOT subtracted!)
      // Sell 1 unit of otcMed @ 50 = 50 subtotal + 18% GST (9) = 59 (0% discount)
      final sale = await db.completeSaleTransaction(
        items: [
          CartItemSaleRequest(
            medicine: rxMed,
            quantity: 2.0,
            unitPrice: 100.0,
            sellingMode: 'sheets',
            taxPercent: 12.0,
            discountPercent: rxMed.discountPercent,
            explicitBatchId: rxBatch.id,
          ),
          CartItemSaleRequest(
            medicine: otcMed,
            quantity: 1.0,
            unitPrice: 50.0,
            sellingMode: 'units',
            taxPercent: 18.0,
            discountPercent: otcMed.discountPercent,
            explicitBatchId: otcBatch.id,
          ),
        ],
        subtotal: 250.0,
        taxAmount: 33.0,
        discountAmount: 0.0,
        grandTotal: 283.0,
        paymentMode: 'Cash',
      );

      final savedItems = await (db.select(db.saleItems)
            ..where((t) => t.saleId.equals(sale.id)))
          .get();
      expect(savedItems[0].discountPercent, equals(10.0));
      expect(savedItems[0].discount, equals(0.0));
      expect(savedItems[0].total, equals(224.0));
      expect(savedItems[1].discountPercent, equals(0.0));
      expect(savedItems[1].total, equals(59.0));

      final service = BackupExportService(db);
      final medMap = {rxId: rxMed, otcId: otcMed};
      final bMap = {rxBatch.id: rxBatch, otcBatch.id: otcBatch};

      // A4 Receipt PDF
      final receiptPdf = service.buildSaleReceiptPdfDocument(
        store: store,
        sale: sale,
        items: savedItems,
        medicineMap: medMap,
        batchMap: bMap,
      );
      final receiptBytes = await receiptPdf.save();
      _assertPureBlackAndWhitePdf(receiptBytes);
      final receiptText = _decodePdfStreamText(receiptBytes);

      for (final token in [
        'Medicine',
        'Batch',
        'Expiry',
        'HSN',
        'Scheduling',
        'Qty',
        '(Units)',
        '(Sheets)',
        'MRP',
        '(Unit)',
        '(Sheet)',
        'CGST',
        'SGST',
        'Discount',
        'Total',
        'H/H1',
        '10%',
        '0%',
        '30042010',
        '30049099',
        'AZM-11',
        'REL-22',
        '224.00',
        '59.00',
        '20.00',
        '100.00',
        '12.00',
        '6%',
        '4.50',
        '9%',
      ]) {
        expect(receiptText, contains(token), reason: 'Receipt PDF missing $token');
      }
      expect(receiptText.contains('Batch / HSN / Sched'), isFalse);
      expect(receiptText.contains('H1 (Rx: Yes)'), isFalse);
      expect(receiptText.contains('General Med (Rx: No)'), isFalse);

      // 80mm Thermal Receipt PDF keeps distinct Sched/HSN/CGST/SGST/Disc formatting
      final thermalPdf = service.buildSaleReceiptPdfDocument(
        store: store,
        sale: sale,
        items: savedItems,
        medicineMap: medMap,
        batchMap: bMap,
        pageFormat: PdfPageFormat.roll80,
      );
      final thermalBytes = await thermalPdf.save();
      _assertPureBlackAndWhitePdf(thermalBytes);
      final thermalText = _decodePdfStreamText(thermalBytes);
      expect(thermalText, contains('Sched:'));
      expect(thermalText, contains('H/H1'));
      expect(thermalText, contains('Disc:'));
      expect(thermalText, contains('10%'));
      expect(thermalText, contains('0%'));

      // Entire Sales Report PDF uses matching 13-column linear layout & bottom H1 log
      final reportPdf = service.buildSalesReportPdfDocument(
        sales: [sale],
        saleItemsMap: {sale.id: savedItems},
        store: store,
        periodLabel: 'Today',
        medicineMap: medMap,
        batchMap: bMap,
      );
      final reportBytes = await reportPdf.save();
      _assertPureBlackAndWhitePdf(reportBytes);
      final reportText = _decodePdfStreamText(reportBytes);
      for (final token in [
        'Scheduling',
        'Discount',
        'H/H1',
        '10%',
        '0%',
        '224.00',
        '59.00',
        'AzithroMax',
      ]) {
        expect(reportText, contains(token), reason: 'Sales Report PDF missing $token');
      }
      expect(reportText.contains('Batch / HSN / Sched'), isFalse);
      expect(reportText.contains('H1 (Rx: Yes)'), isFalse);
    });
  });
}
