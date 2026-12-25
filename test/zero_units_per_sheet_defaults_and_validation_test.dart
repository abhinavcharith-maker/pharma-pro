import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_pro/core/config/activation_config.dart';
import 'package:pharmacy_pro/core/config/ai_secrets.g.dart';
import 'package:pharmacy_pro/core/data/medicine_catalogue.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/theme/app_theme.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';
import 'package:pharmacy_pro/features/stock_management/stock_management_screen.dart';
import 'package:pharmacy_pro/features/stock_management/widgets/find_medicines_tab_view.dart';

Future<void> _seedActiveEntitlement(AppDatabase db) async {
  const instId = 'inst-ups-test-001';
  await EntitlementStorage.saveInstallationId(instId);
  final entitlement = Entitlement(
    customerId: 'CUST-UPS-01',
    customerName: 'Test Pharmacy',
    accountType: 'PAID',
    planType: 'PERMANENTLY_PAID',
    isPermanent: true,
    status: 'ACTIVE',
    installationId: instId,
    entitlementId: 'ent-ups-001',
    issuedAt: DateTime.now().toUtc().toIso8601String(),
    appName: ActivationConfig.appName,
    signature: 'test-sig',
  );
  await EntitlementStorage.saveEntitlement(
    entitlement: entitlement,
    token: 'tok-ups-001',
  );
  await ActivationService.saveActivationState(
    ActivationRecord(
      state: ActivationState.activated,
      installationId: instId,
      customerId: 'CUST-UPS-01',
      activatedAt: DateTime.now().toUtc().toIso8601String(),
    ),
    db,
  );
  await db.setKeyValue('app_installation_id', instId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;

  setUp(() async {
    EntitlementStorage.clearMemoryCache();
    await EntitlementStorage.deleteFallbackFilesForTesting();
    await EntitlementStorage.clearEntitlement();
    AiInvoiceService.resetGuardsForTesting();
    AiSecrets.testApiKeyOverride = 'test-key-ups-0';
    AiInvoiceService.connectivityChecker = () async => true;
    AiInvoiceService.httpClientFactory = null;
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    AiInvoiceService.connectivityChecker = null;
    AiInvoiceService.httpClientFactory = null;
    AiSecrets.testApiKeyOverride = null;
    await db.close();
  });

  group('Zero Units-Per-Sheet Defaults & Mandatory Validation', () {
    test(
      'All ~814 Find Medicine profiles start with unitsPerSheet == 0 in catalog & DB',
      () async {
        expect(kCanonicalDefaultMedicineCatalogue.length, greaterThanOrEqualTo(800));
        for (final catMed in kCanonicalDefaultMedicineCatalogue) {
          expect(
            catMed.unitsPerSheet,
            equals(0),
            reason: '${catMed.displayName} should start with 0 unitsPerSheet',
          );
        }

        // Trigger beforeOpen/seeding on first install
        await db.getSettings();
        final dbCatalog = await db.getCatalogMedicinesPaged(limit: 1000, offset: 0);
        expect(
          dbCatalog.totalCount,
          equals(kCanonicalDefaultMedicineCatalogue.length),
        );
        for (final row in dbCatalog.items) {
          expect(
            row.unitsPerSheet,
            equals(0),
            reason: 'DB catalog row ${row.name} must have units_per_sheet = 0',
          );
        }

        // Seeded General Med sheet profiles also start at 0 until edited/stocked
        await db.ensureGeneralMedProfilesSeeded();
        final generalMeds = await (db.select(
          db.medicines,
        )..where((m) => m.company.equals('General Med'))).get();
        expect(generalMeds, isNotEmpty);
        for (final m in generalMeds.where((m) => m.soldAs == 'sheets')) {
          expect(m.unitsPerSheet, equals(0));
        }
      },
    );

    test(
      'AI Invoice extraction leaves unitsPerSheet as 0 (never guesses 10) when not printed on invoice',
      () async {
        await _seedActiveEntitlement(db);
        AiInvoiceService.httpClientFactory = () => MockClient((req) async {
              final url = req.url.toString();
              if (url.contains('invoice-quota')) {
                return http.Response(
                  jsonEncode({
                    'allowed': true,
                    'remaining': 4,
                    'usedCount': 1,
                    'monthlyLimit': 5,
                  }),
                  200,
                );
              }
              return http.Response(
                jsonEncode({
                  'candidates': [
                    {
                      'content': {
                        'parts': [
                          {
                            'text': jsonEncode({
                              'supplierName': 'Medico Traders',
                              'invoiceNumber': 'INV-900',
                              'items': [
                                {
                                  'medicineName': 'Dolo 650',
                                  'quantity': 5,
                                  'quantityType': 'sheets',
                                  'purchaseRate': 28.0,
                                  'rateType': 'per_sheet',
                                  'unitsPerSheet': null,
                                },
                              ],
                            }),
                          },
                        ],
                      },
                    },
                  ],
                }),
                200,
              );
            });

        final paddedPdf = Uint8List.fromList(
          utf8.encode(
            '%PDF-1.4\n1 0 obj\n<< /Length 20 >>\nstream\nhello invoice\nendstream\nendobj\n${' ' * 200}',
          ),
        );
        final res = await AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: paddedPdf,
          fileName: 'inv.pdf',
        );
        expect(res.items, hasLength(1));
        expect(res.items.first.unitsPerSheet, equals(0));
      },
    );

    testWidgets(
      'Review Scanned Purchase -> Create New Medicine Profile initializes Units Per Sheet to 0 and enforces > 0 for Tablet/Sheet',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final supId = await tester.runAsync(
          () => db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Apex Agencies',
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

        final item = ReceiptExtractedItem(
          id: 'ai_create_0',
          rawLine: 'PANTOP 40 5 SHT',
          extractedName: 'Pantop 40',
          sheets: 5,
          unitsPerSheet: 0, // When not printed on invoice, Create New Medicine Profile starts at 0
          sheetRate: 90.0,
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
                initialItems: [item],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Create New Medicine Profile'));
        await tester.pumpAndSettle();

        final upsFieldFinder = find.byKey(
          const Key('input_create_med_units_per_sheet'),
        );
        expect(upsFieldFinder, findsOneWidget);
        final upsField = tester.widget<TextFormField>(upsFieldFinder);
        expect(upsField.controller?.text, equals('0'));

        // Fill required selling prices & clear quantity to 0 -> both invalid fields highlight in red
        await tester.enterText(
          find.byKey(const Key('input_create_med_quantity')),
          '0',
        );
        await tester.enterText(
          find.byKey(const Key('input_create_med_sheet_selling')),
          '120',
        );
        await tester.enterText(
          find.byKey(const Key('input_create_med_unit_selling')),
          '12',
        );
        final createBtn = find.byKey(const Key('btn_confirm_create_profile'));
        await tester.ensureVisible(createBtn);
        await tester.tap(createBtn);
        await tester.pumpAndSettle();

        expect(find.text('Enter units per sheet (> 0)'), findsOneWidget);
        expect(find.text('Enter valid quantity (> 0)'), findsOneWidget);
        final upsDecorator = tester.widget<InputDecorator>(
          find.descendant(
            of: upsFieldFinder,
            matching: find.byType(InputDecorator),
          ),
        );
        expect(
          upsDecorator.decoration.errorBorder?.borderSide.color,
          equals(AppColors.error),
        );
        expect(
          upsDecorator.decoration.fillColor,
          equals(const Color(0xFFFEF2F2)),
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Find Medicines removes prefilled strip text and Add/Create Manual Medicine defaults Units Per Sheet to 0 & mandates > 0 for Sheets/Tablets',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 920));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.runAsync(() => db.getSettings());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: FindMedicinesTabView(
                  onAddMedicine: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();

        expect(find.textContaining('Strip of '), findsNothing);

        // Open AddMedicineModalSheet with manual create (initialUnitsPerSheet: null) and Find Medicine (0)
        for (final initUps in [null, 0]) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [databaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                home: Scaffold(
                  body: AddMedicineModalSheet(
                    initialName: 'New Tab 500mg',
                    initialSoldAs: 'sheets',
                    initialUnitsPerSheet: initUps,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final upsField = tester.widget<TextFormField>(
            find.byKey(const Key('input_add_med_units_per_sheet')),
          );
          expect(upsField.controller?.text, equals('0'));

          // Enter price without changing unitsPerSheet from 0 -> validation error on Save
          await tester.enterText(
            find.byKey(const Key('input_add_med_unit_price')),
            '5.00',
          );
          final saveBtn = find.byKey(const Key('save_and_initialize_stock_btn'));
          await tester.ensureVisible(saveBtn);
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();

          expect(
            find.text('Units per sheet is required (> 0)'),
            findsOneWidget,
          );
        }

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
