import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/features/stock_management/stock_management_screen.dart';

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

  late Directory tempDir;
  late AppDatabase db;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('pharmapro_stock_batch_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(tempDir);
    db = AppDatabase(NativeDatabase.memory());
    await db.updateSettings(
      const StoreSettingsCompanion(
        storeName: drift.Value('Pharma Pro Plus Test Store'),
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<void> pumpStockScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: StockManagementScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Stock Management Batch Auto-Suggest & Edit Profile Batches', () {
    testWidgets(
      '1. Add Quantity suggests existing matching batches, auto-fills batch & expiry on tap, and creates new batch when unmatched',
      (tester) async {
        final medId = await db
            .into(db.medicines)
            .insert(
              MedicinesCompanion.insert(
                name: 'Amoxil 500mg',
                strength: '',
                company: 'Glaxo',
                placement: 'Rack A1',
                soldAs: 'sheets',
                unitsPerSheet: const drift.Value(10),
                sellingPrice: 12.0,
                minStockThreshold: 10.0,
              ),
            );

        final b1Id = await db.assignBatchToMedicine(
          medicineId: medId,
          batchNumber: 'AMX-101',
          expiryDate: DateTime(2028, 8, 28),
          reminderDays: 90,
        );
        await db.updateBatchDetails(
          batchId: b1Id,
          quantity: 30.0,
          batchNumber: 'AMX-101',
          expiryDate: DateTime(2028, 8, 28),
          purchasePrice: 4.5,
          reminderDays: 90,
        );

        final b2Id = await db.assignBatchToMedicine(
          medicineId: medId,
          batchNumber: 'BTH-202',
          expiryDate: DateTime(2029, 1, 15),
          reminderDays: 90,
        );
        await db.updateBatchDetails(
          batchId: b2Id,
          quantity: 20.0,
          batchNumber: 'BTH-202',
          expiryDate: DateTime(2029, 1, 15),
          purchasePrice: 5.0,
          reminderDays: 90,
        );

        await pumpStockScreen(tester);

        // Open Add Quantity modal sheet
        await tester.tap(find.text('Add').first);
        await tester.pumpAndSettle();

        final batchField = find.byKey(const Key('input_add_stock_batch_number'));
        expect(batchField, findsOneWidget);

        // Focus & type partial batch prefix -> only matching batches appear
        await tester.tap(batchField);
        await tester.pump();
        await tester.enterText(batchField, 'AMX');
        await tester.pump();

        expect(find.byKey(const Key('add_stock_batch_suggestions')), findsOneWidget);
        expect(find.byKey(const ValueKey('batch_suggestion_AMX-101')), findsOneWidget);
        expect(find.byKey(const ValueKey('batch_suggestion_BTH-202')), findsNothing);

        // Tap suggestion -> auto-fills batch number and expiry date (08/2028)
        await tester.ensureVisible(
          find.byKey(const ValueKey('batch_suggestion_AMX-101')),
        );
        await tester.tap(find.byKey(const ValueKey('batch_suggestion_AMX-101')));
        await tester.pump();

        final batchEditable = tester.widget<EditableText>(
          find.descendant(of: batchField, matching: find.byType(EditableText)),
        );
        expect(batchEditable.controller.text, 'AMX-101');

        final expiryEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('add_stock_expiry_input')),
            matching: find.byType(EditableText),
          ),
        );
        expect(expiryEditable.controller.text, '08/2028');

        // Add 2 sheets (20 units) -> increments AMX-101 from 30 to 50
        await tester.enterText(find.byKey(const Key('input_add_qty_sheets')), '2');
        await tester.pump();

        final addStockBtn = find.byKey(const Key('btn_add_stock_to_inventory'));
        await tester.ensureVisible(addStockBtn);
        await tester.tap(addStockBtn);
        await tester.pumpAndSettle();

        // Confirm in AddStockConfirmationDialog and dismiss _AddStockSuccessDialog
        await tester.tap(find.text('CONFIRM'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('DONE'));
        await tester.pumpAndSettle();

        final batchesAfterIncrement = await db.getBatchesForMedicine(medId);
        expect(batchesAfterIncrement.length, 2);
        final updatedAmx = batchesAfterIncrement.firstWhere(
          (b) => b.batchNumber == 'AMX-101',
        );
        expect(updatedAmx.quantity, 50.0);

        // Re-open Add Quantity sheet and enter an unmatched batch number -> creates new batch
        await tester.tap(find.text('Add').first);
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('input_add_qty_sheets')), '2');
        await tester.enterText(batchField, 'NEW-999');
        await tester.pump();

        expect(find.text('New batch — will be created on save'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('input_add_stock_batch_cost_sheet')),
        );
        await tester.enterText(
          find.byKey(const Key('input_add_stock_batch_cost_sheet')),
          '60',
        );
        await tester.pump();

        // Pick expiry date via the readOnly ExpiryMonthYearInputField picker
        await tester.ensureVisible(
          find.byKey(const Key('add_stock_expiry_input')),
        );
        await tester.tap(find.byKey(const Key('add_stock_expiry_input')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Next Year'));
        await tester.pump();
        await tester.tap(find.text('Oct'));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('btn_confirm_month_year_expiry')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(addStockBtn);
        await tester.tap(addStockBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.text('CONFIRM'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('DONE'));
        await tester.pumpAndSettle();

        final batchesAfterCreate = await db.getBatchesForMedicine(medId);
        expect(batchesAfterCreate.length, 3);
        final createdNew = batchesAfterCreate.firstWhere(
          (b) => b.batchNumber == 'NEW-999',
        );
        expect(createdNew.quantity, 20.0);
        expect(createdNew.expiryDate.month, 10);
        expect(createdNew.expiryDate.year, DateTime.now().year + 1);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      '2. Edit Medicine Profile bottom Batches section shows batches and allows editing sheet price, unit price, quantity, batch number, and expiry date',
      (tester) async {
        final medId = await db
            .into(db.medicines)
            .insert(
              MedicinesCompanion.insert(
                name: 'Cetirizine 10mg',
                strength: '',
                company: 'Dr Reddy',
                placement: 'Rack B2',
                soldAs: 'sheets',
                unitsPerSheet: const drift.Value(10),
                sellingPrice: 5.0,
                minStockThreshold: 10.0,
              ),
            );

        final batchId = await db.assignBatchToMedicine(
          medicineId: medId,
          batchNumber: 'CET-01',
          expiryDate: DateTime(2028, 5, 31),
          reminderDays: 90,
        );
        await db.updateBatchDetails(
          batchId: batchId,
          quantity: 40.0,
          batchNumber: 'CET-01',
          expiryDate: DateTime(2028, 5, 31),
          purchasePrice: 2.0,
          reminderDays: 90,
        );

        await pumpStockScreen(tester);

        // Open Edit Medicine Profile modal
        await tester.tap(find.text('Edit').first);
        await tester.pumpAndSettle();

        final batchesSection = find.byKey(const Key('edit_profile_batches_section'));
        await tester.ensureVisible(batchesSection);
        await tester.pump();

        expect(batchesSection, findsOneWidget);
        expect(find.text('Batches (1)'), findsOneWidget);
        expect(find.text('CET-01'), findsOneWidget);

        // Tap edit button for that batch inside Edit Medicine Profile
        final editBatchBtn = find.byKey(ValueKey('btn_edit_profile_batch_$batchId'));
        await tester.ensureVisible(editBatchBtn);
        await tester.tap(editBatchBtn);
        await tester.pumpAndSettle();

        expect(find.text('Edit Batch Details'), findsOneWidget);
        expect(find.byKey(const Key('input_edit_batch_number')), findsOneWidget);
        expect(find.byKey(const Key('input_edit_batch_expiry_date')), findsOneWidget);
        expect(
          find.byKey(const Key('input_edit_batch_purchase_price_sheet')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('input_edit_batch_purchase_price')), findsOneWidget);
        expect(find.byKey(const Key('input_edit_batch_sheets')), findsOneWidget);
        expect(find.byKey(const Key('input_edit_batch_units')), findsOneWidget);

        // Edit batch number, expiry (2028 -> 2029 Nov), price per sheet (auto-syncs unit price), and quantity (6 sheets + 4 units = 64)
        await tester.enterText(
          find.byKey(const Key('input_edit_batch_number')),
          'CET-01-REV',
        );
        await tester.tap(find.byKey(const Key('btn_edit_batch_pick_expiry')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Next Year'));
        await tester.pump();
        await tester.tap(find.text('Nov'));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('btn_confirm_month_year_expiry')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('input_edit_batch_purchase_price_sheet')),
          '35',
        );
        await tester.enterText(find.byKey(const Key('input_edit_batch_sheets')), '6');
        await tester.enterText(find.byKey(const Key('input_edit_batch_units')), '4');
        await tester.pump();

        // Confirm synced unit cost
        final unitCostEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('input_edit_batch_purchase_price')),
            matching: find.byType(EditableText),
          ),
        );
        expect(unitCostEditable.controller.text, '3.50');

        await tester.tap(find.byKey(const Key('btn_save_edit_batch_details')));
        await tester.pumpAndSettle();

        final updatedBatch = await (db.select(
          db.batches,
        )..where((b) => b.id.equals(batchId))).getSingle();
        expect(updatedBatch.batchNumber, 'CET-01-REV');
        expect(updatedBatch.purchasePrice, 3.5);
        expect(updatedBatch.quantity, 64.0);
        expect(updatedBatch.expiryDate.month, 11);
        expect(updatedBatch.expiryDate.year, 2029);

        // Edit profile bottom Batches list refreshed to display updated batch
        expect(find.text('CET-01-REV'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      '3. Batches button (BatchAssignmentSheet) uses shared dialog to edit price per sheet, price per unit, and quantity',
      (tester) async {
        final medId = await db
            .into(db.medicines)
            .insert(
              MedicinesCompanion.insert(
                name: 'Paracetamol 650',
                strength: '',
                company: 'GSK',
                placement: 'Rack C1',
                soldAs: 'sheets',
                unitsPerSheet: const drift.Value(15),
                sellingPrice: 8.0,
                minStockThreshold: 10.0,
              ),
            );

        final batchId = await db.assignBatchToMedicine(
          medicineId: medId,
          batchNumber: 'PAR-50',
          expiryDate: DateTime(2028, 9, 30),
          reminderDays: 90,
        );
        await db.updateBatchDetails(
          batchId: batchId,
          quantity: 15.0,
          batchNumber: 'PAR-50',
          expiryDate: DateTime(2028, 9, 30),
          purchasePrice: 2.0,
          reminderDays: 90,
        );

        await pumpStockScreen(tester);

        // Tap Batches button on medicine card to open BatchAssignmentSheet
        await tester.tap(find.byKey(ValueKey('btn_batches_$medId')));
        await tester.pumpAndSettle();

        // Tap edit button for that batch inside BatchAssignmentSheet
        await tester.tap(find.byKey(ValueKey('btn_edit_batch_$batchId')));
        await tester.pumpAndSettle();

        expect(find.text('Edit Batch Details'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('input_edit_batch_purchase_price_sheet')),
          '90',
        );
        await tester.enterText(find.byKey(const Key('input_edit_batch_sheets')), '3');
        await tester.enterText(find.byKey(const Key('input_edit_batch_units')), '2');
        await tester.pump();

        // Unit price = 90 / 15 = 6
        final unitCostEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('input_edit_batch_purchase_price')),
            matching: find.byType(EditableText),
          ),
        );
        expect(unitCostEditable.controller.text, '6');

        await tester.tap(find.byKey(const Key('btn_save_edit_batch_details')));
        await tester.pumpAndSettle();

        final updatedBatch = await (db.select(
          db.batches,
        )..where((b) => b.id.equals(batchId))).getSingle();
        expect(updatedBatch.purchasePrice, 6.0);
        expect(updatedBatch.quantity, 47.0); // 3 * 15 + 2

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });
}
