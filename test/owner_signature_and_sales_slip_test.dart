import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pharmacy_pro/core/config/activation_config.dart';
import 'package:pharmacy_pro/core/config/ai_secrets.g.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/backup_export_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/features/profile/profile_screen.dart';
import 'package:pharmacy_pro/features/profile/widgets/owner_signature_upload_sheet.dart';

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

/// Builds a synthetic phone-like JPG photo with uneven warm/shadow paper
/// lighting + cursive dark signature strokes in the center (+ optional
/// border desk mark outside the tight crop box).
Uint8List _buildSyntheticSignaturePhotoJpg({
  int width = 320,
  int height = 160,
  bool includeInkStrokes = true,
  bool includeBorderNoise = true,
}) {
  final canvas = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      // Simulate left-to-right uneven shadow gradient on cream paper
      final t = x / (width - 1);
      final base = (165 + t * 80).round().clamp(0, 255);
      canvas.setPixelRgb(x, y, base, base - 3, base - 8);
    }
  }

  if (includeBorderNoise) {
    // Dark desk corner outside signature crop region
    for (var y = 0; y < 14; y++) {
      for (var x = 0; x < 18; x++) {
        canvas.setPixelRgb(x, y, 25, 25, 25);
      }
    }
  }

  if (includeInkStrokes) {
    // Draw clean multi-stroke dark signature inside normalized 150..850 box
    for (var x = 70; x < 245; x++) {
      final norm = (x - 70) / 175.0;
      final cy = (80 + 26 * (norm * 6.28).clamp(-1.0, 1.0)).round();
      final wave = (82 + (22 * (((x * 3) % 40) - 20) / 20.0)).round();
      for (var dy = -2; dy <= 2; dy++) {
        final y1 = (cy + dy).clamp(25, height - 25);
        final y2 = (wave + dy).clamp(25, height - 25);
        canvas.setPixelRgb(x, y1, 18, 22, 32);
        if (x % 2 == 0) {
          canvas.setPixelRgb(x, y2, 22, 26, 38);
        }
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

Future<void> _seedActiveEntitlement(
  AppDatabase db, {
  String customerId = 'CUST-SIG-01',
}) async {
  const instId = 'inst-sig-test-001';
  await EntitlementStorage.saveInstallationId(instId);
  await EntitlementStorage.saveCustomerCredentials(
    email: 'owner@apollo.test',
    mobile: '9876543210',
  );
  final entitlement = Entitlement(
    customerId: customerId,
    customerName: 'Apollo Care Meds',
    accountType: 'PAID',
    planType: 'PERMANENTLY_PAID',
    isPermanent: true,
    status: 'ACTIVE',
    installationId: instId,
    entitlementId: 'ent-sig-001',
    issuedAt: DateTime.now().toUtc().toIso8601String(),
    appName: ActivationConfig.appName,
    signature: 'test-sig',
  );
  await EntitlementStorage.saveEntitlement(
    entitlement: entitlement,
    token: 'tok-sig-test-001',
  );
  await ActivationService.saveActivationState(
    ActivationRecord(
      state: ActivationState.activated,
      installationId: instId,
      customerId: customerId,
      activatedAt: DateTime.now().toUtc().toIso8601String(),
    ),
    db,
  );
  await db.setKeyValue('app_installation_id', instId);
}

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
    } catch (_) {}
  }
  return buffer.toString();
}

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
      reason: 'Expected pure black/white PDF op, found "${m.group(0)}".',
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
    tempDir = Directory.systemTemp.createTempSync('pharmapro_owner_sig_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(tempDir);
    EntitlementStorage.clearMemoryCache();
    await EntitlementStorage.deleteFallbackFilesForTesting();
    await EntitlementStorage.clearEntitlement();
    AiInvoiceService.resetGuardsForTesting();
    AiInvoiceService.nowProvider = () => DateTime(2026, 11, 27, 12, 0);
    AiSecrets.testApiKeyOverride = 'TEST-GEMINI-KEY-XYZ';
    AiSecrets.testModelOverride = 'gemini-3.8-flash';
    AiInvoiceService.connectivityChecker = () async => true;
    AiInvoiceService.httpClientFactory = null;
    db = AppDatabase(NativeDatabase.memory());
    await db.getSettings();
  });

  tearDown(() async {
    AiInvoiceService.connectivityChecker = null;
    AiInvoiceService.httpClientFactory = null;
    AiInvoiceService.nowProvider = () => DateTime.now();
    AiSecrets.testApiKeyOverride = null;
    AiSecrets.testModelOverride = null;
    AiInvoiceService.resetGuardsForTesting();
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Signature image cleanup & validation', () {
    test('removeSignatureBackgroundToPng removes shadow background, crops desk noise, and outputs tiny transparent black-ink PNG', () {
      final rawJpg = _buildSyntheticSignaturePhotoJpg(
        includeInkStrokes: true,
        includeBorderNoise: true,
      );

      final pngBytes = AiInvoiceService.removeSignatureBackgroundToPng(
        rawJpg,
        ymin: 160,
        xmin: 180,
        ymax: 860,
        xmax: 860,
        inkPolarity: 'dark_on_light',
      );

      expect(pngBytes.length, greaterThan(100));
      expect(pngBytes.length, lessThanOrEqualTo(48 * 1024));

      final decoded = img.decodePng(pngBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, lessThanOrEqualTo(360));
      expect(decoded.height, lessThanOrEqualTo(120));

      // Corner pixels must be completely transparent (background removed)
      expect(decoded.getPixel(0, 0).a, equals(0));
      expect(decoded.getPixel(decoded.width - 1, 0).a, equals(0));
      expect(decoded.getPixel(0, decoded.height - 1).a, equals(0));

      // Ink strokes must be pure dark black with strong opacity
      var darkOpaqueCount = 0;
      for (var y = 0; y < decoded.height; y++) {
        for (var x = 0; x < decoded.width; x++) {
          final p = decoded.getPixel(x, y);
          if (p.a > 120) {
            expect(p.r, lessThanOrEqualTo(15));
            expect(p.g, lessThanOrEqualTo(15));
            expect(p.b, lessThanOrEqualTo(15));
            darkOpaqueCount++;
          }
        }
      }
      expect(darkOpaqueCount, greaterThan(40));
    });

    test('blank paper photo throws NO_SIGNATURE_DETECTED', () {
      final blankJpg = _buildSyntheticSignaturePhotoJpg(
        includeInkStrokes: false,
        includeBorderNoise: false,
      );

      expect(
        () => AiInvoiceService.removeSignatureBackgroundToPng(blankJpg),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'NO_SIGNATURE_DETECTED',
          ),
        ),
      );
    });

    test('validateSignatureImageBytes rejects PDFs cleanly', () {
      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n1 0 obj\n'));
      expect(
        () => AiInvoiceService.validateSignatureImageBytes(
          bytes: pdfBytes,
          fileName: 'signature.pdf',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'UNSUPPORTED_FILE_FORMAT',
          ),
        ),
      );
    });
  });

  group('Shared monthly AI quota & Gemini signature processing', () {
    test('uses shared 4-credit pool with supplier AI, blocks offline without charging, and releases failed reservations', () async {
      await _seedActiveEntitlement(db);
      final rawJpg = _buildSyntheticSignaturePhotoJpg();
      final pdfBytes = Uint8List.fromList(
        utf8.encode('%PDF-1.4\n%supplier-invoice\n1 0 obj\n<<>>\nendobj\n'),
      );

      var serverUsed = 0;
      const serverLimit = 4;
      var releasedCount = 0;
      var nextGeminiShouldRejectSignature = false;

      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
        final url = req.url.toString();
        if (url == ActivationConfig.aiInvoiceQuotaUrl) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final action = body['action']?.toString();
          if (action == 'reserve') {
            if (serverUsed >= serverLimit) {
              return http.Response(
                jsonEncode({
                  'error': 'Limit reached',
                  'quota': {
                    'customerId': 'CUST-SIG-01',
                    'monthKey': AiInvoiceService.currentMonthWindow().monthKey,
                    'accessType': 'LIMITED',
                    'isUnlimited': false,
                    'limit': serverLimit,
                    'used': serverUsed,
                    'remaining': 0,
                  },
                }),
                429,
              );
            }
            return http.Response(
              jsonEncode({
                'reservationId': 'res-${serverUsed + 1}',
                'quota': {
                  'customerId': 'CUST-SIG-01',
                  'monthKey': AiInvoiceService.currentMonthWindow().monthKey,
                  'accessType': 'LIMITED',
                  'isUnlimited': false,
                  'limit': serverLimit,
                  'used': serverUsed,
                  'remaining': serverLimit - serverUsed,
                },
              }),
              200,
            );
          }
          if (action == 'commit') {
            serverUsed++;
          } else if (action == 'release') {
            releasedCount++;
          }
          return http.Response(
            jsonEncode({
              'quota': {
                'customerId': 'CUST-SIG-01',
                'monthKey': AiInvoiceService.currentMonthWindow().monthKey,
                'accessType': 'LIMITED',
                'isUnlimited': false,
                'limit': serverLimit,
                'used': serverUsed,
                'remaining': (serverLimit - serverUsed).clamp(0, serverLimit),
              },
            }),
            200,
          );
        }

        // Gemini endpoint mock
        final payload = jsonDecode(req.body) as Map<String, dynamic>;
        final promptText =
            ((payload['contents'] as List).first['parts'] as List)
                    .first['text']
                as String;

        if (promptText.contains('uploaded pharmacy owner signature photo')) {
          final jsonReply = nextGeminiShouldRejectSignature
              ? {
                  'hasSignature': false,
                  'rejectionReason': 'No signature ink detected.',
                  'inkPolarity': 'dark_on_light',
                }
              : {
                  'hasSignature': true,
                  'inkPolarity': 'dark_on_light',
                  'cropBox': {
                    'ymin': 150,
                    'xmin': 160,
                    'ymax': 860,
                    'xmax': 860,
                  },
                };
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': jsonEncode(jsonReply)},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }

        // Invoice extraction reply
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'invoiceNumber': 'INV-9001',
                        'invoiceDate': '2026-11-27',
                        'items': [
                          {
                            'n': 'Dolo 650',
                            'q': 10,
                            'qt': 'sheets',
                            'r': 25.0,
                            'mrp': 30.0,
                            'rt': 'per_sheet',
                            'ups': 15,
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

      // 1. Offline guard fails cleanly without charging quota
      AiInvoiceService.connectivityChecker = () async => false;
      await expectLater(
        () => AiInvoiceService.processOwnerSignatureBytes(
          db: db,
          bytes: rawJpg,
          fileName: 'sig.jpg',
        ),
        throwsA(
          isA<AiInvoiceException>()
              .having((e) => e.code, 'code', 'OFFLINE')
              .having((e) => e.isOffline, 'isOffline', isTrue),
        ),
      );
      expect(serverUsed, 0);

      // 2. Signature processing uses 1 credit from shared pool (4 -> 3 remaining)
      AiInvoiceService.connectivityChecker = () async => true;
      final sigRes = await AiInvoiceService.processOwnerSignatureBytes(
        db: db,
        bytes: rawJpg,
        fileName: 'sig.jpg',
      );
      expect(sigRes.pngBytes.length, lessThanOrEqualTo(48 * 1024));
      expect(sigRes.quota.used, 1);
      expect(sigRes.quota.remaining, 3);
      expect(sigRes.quota.limit, 4);
      expect(serverUsed, 1);

      // 3. Failed Gemini signature detection releases reservation & charges 0 credits
      nextGeminiShouldRejectSignature = true;
      await expectLater(
        () => AiInvoiceService.processOwnerSignatureBytes(
          db: db,
          bytes: rawJpg,
          fileName: 'sig_bad.jpg',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'NO_SIGNATURE_DETECTED',
          ),
        ),
      );
      expect(serverUsed, 1);
      expect(releasedCount, 1);

      // 4. Supplier invoice analysis shares the EXACT SAME pool (3 -> 2 remaining)
      nextGeminiShouldRejectSignature = false;
      final invRes = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: pdfBytes,
        fileName: 'supplier_inv.pdf',
        allowDuplicateResubmit: true,
      );
      expect(invRes.quota.used, 2);
      expect(invRes.quota.remaining, 2);
      expect(invRes.quota.limit, 4);
      expect(serverUsed, 2);

      // 5. Advance mock clock past 1-minute burst throttle, consume last 2 credits, then block
      final baseTime = AiInvoiceService.nowProvider();
      AiInvoiceService.nowProvider =
          () => baseTime.add(const Duration(minutes: 2));

      final sigRes2 = await AiInvoiceService.processOwnerSignatureBytes(
        db: db,
        bytes: rawJpg,
        fileName: 'sig2.jpg',
      );
      expect(sigRes2.quota.remaining, 1);

      final invRes2 = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: pdfBytes,
        fileName: 'supplier_inv2.pdf',
        allowDuplicateResubmit: true,
      );
      expect(invRes2.quota.remaining, 0);

      await expectLater(
        () => AiInvoiceService.processOwnerSignatureBytes(
          db: db,
          bytes: rawJpg,
          fileName: 'sig3.jpg',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'AI_MONTHLY_LIMIT_REACHED',
          ),
        ),
      );
    });
  });

  group('Database storage, backup/restore, and Sales Slip PDF placement', () {
    test('signature persists in DB, round-trips through backup/restore, and clears cleanly', () async {
      final rawJpg = _buildSyntheticSignaturePhotoJpg();
      final sigPng = AiInvoiceService.removeSignatureBackgroundToPng(rawJpg);

      await db.saveOwnerSignatureBytes(sigPng);
      expect(await db.getOwnerSignatureBytes(), equals(sigPng));
      expect(await db.watchOwnerSignatureBytes().first, equals(sigPng));

      final payload = await db.exportBackupPayload();
      final db2 = AppDatabase(NativeDatabase.memory());
      try {
        await db2.restoreBackupPayload(payload);
        expect(await db2.getOwnerSignatureBytes(), equals(sigPng));
      } finally {
        await db2.close();
      }

      await db.saveOwnerSignatureBytes(null);
      expect(await db.getOwnerSignatureBytes(), isNull);
    });

    test('sales slip PDF (A4 & thermal) embeds signature image above Pharmacy Owner Signature in B&W', () async {
      final rawJpg = _buildSyntheticSignaturePhotoJpg();
      final sigPng = AiInvoiceService.removeSignatureBackgroundToPng(rawJpg);
      await db.saveOwnerSignatureBytes(sigPng);

      final store = await db.getSettings();
      final medId = await db.addMedicineWithInitialStock(
        name: 'Paracetamol 650mg',
        placement: 'A1',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 30.0,
        minStockThreshold: 5.0,
        initialQuantity: 20.0,
        hsnCode: '30049099',
        gstPercentage: 12.0,
      );
      final med = await (db.select(db.medicines)
        ..where((t) => t.id.equals(medId))).getSingle();

      final saleId = await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-SIG-101',
          saleDate: drift.Value(DateTime(2026, 11, 27, 14, 30)),
          subtotal: 26.79,
          taxAmount: const drift.Value(3.21),
          grandTotal: 30.0,
          paymentMode: const drift.Value('Cash'),
        ),
      );
      final sale = await (db.select(db.sales)
        ..where((t) => t.id.equals(saleId))).getSingle();

      final saleItemId = await db.into(db.saleItems).insert(
        SaleItemsCompanion.insert(
          saleId: saleId,
          medicineId: medId,
          medicineName: med.name,
          strength: med.strength,
          quantitySold: 10.0,
          unitType: 'sheets',
          unitPrice: 3.0,
          subtotal: 26.79,
          total: 30.0,
        ),
      );
      final saleItem = await (db.select(db.saleItems)
        ..where((t) => t.id.equals(saleItemId))).getSingle();

      final exportService = BackupExportService(db);
      final theme = pw.ThemeData.base();

      for (final fmt in [PdfPageFormat.a4, PdfPageFormat.roll80]) {
        final doc = exportService.buildSaleReceiptPdfDocument(
          store: store,
          sale: sale,
          items: [saleItem],
          medicineMap: {medId: med},
          pageFormat: fmt,
          theme: theme,
          ownerSignatureBytes: sigPng,
        );
        final pdfBytes = await doc.save();
        final streamAscii = _extractPdfStreamAscii(pdfBytes);

        // Must remain pure Black & White and embed image directly above Pharmacy Owner Signature
        _expectPureBlackAndWhitePdf(pdfBytes);
        expect(streamAscii, contains('/Subtype/Image'));
        expect(streamAscii, contains('[(Pharmacy)]TJ'));
        expect(streamAscii, contains('[(Owner)]TJ'));
        expect(streamAscii, contains('[(Signature)]TJ'));
        expect(
          streamAscii.indexOf(' Do '),
          lessThan(streamAscii.indexOf('[(Pharmacy)]TJ')),
        );
      }

      // Download helper automatically picks up signature stored in AppDatabase
      final downloadedPath = await exportService.downloadSaleReceiptPdf(
        store: store,
        sale: sale,
        items: [saleItem],
        medicineMap: {medId: med},
      );
      final downloadedBytes = await File(downloadedPath).readAsBytes();
      final downloadedAscii = _extractPdfStreamAscii(downloadedBytes);
      _expectPureBlackAndWhitePdf(downloadedBytes);
      expect(downloadedAscii, contains('/Subtype/Image'));
      expect(downloadedAscii, contains('/SMask'));
      expect(downloadedAscii, contains(' Do '));
    });
  });

  group('Store Profiles & Settings signature UI', () {
    testWidgets('ProfileScreen displays Upload Signature Photo, quota/internet disclosure, and saved signature preview', (tester) async {
      final store = await tester.runAsync(() => db.getSettings());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            storeSettingsStreamProvider.overrideWith(
              (ref) => Stream.value(store!),
            ),
            businessOverviewStatsProvider.overrideWith(
              (ref) => Stream.value(
                const BusinessOverviewStats(
                  medicinesSold: 0,
                  medicinesPurchased: 0,
                  totalPurchaseAmount: 0,
                  totalSalesAmount: 0,
                  costOfGoodsSold: 0,
                  netProfit: 0,
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final sigCard = find.byKey(const Key('pharmacy_owner_signature_card'));
      await tester.ensureVisible(sigCard);
      await tester.pump();

      expect(sigCard, findsOneWidget);
      expect(
        find.byKey(const Key('btn_upload_signature_photo')),
        findsOneWidget,
      );
      expect(find.text('Upload Signature Photo'), findsOneWidget);
      expect(find.textContaining('shared monthly AI quota'), findsOneWidget);
      expect(find.textContaining('Internet'), findsWidgets);

      // Now persist a signature PNG and verify live preview + Change/Remove actions
      final sigPng = AiInvoiceService.removeSignatureBackgroundToPng(
        _buildSyntheticSignaturePhotoJpg(),
      );
      await tester.runAsync(() => db.saveOwnerSignatureBytes(sigPng));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Change Signature Photo'), findsOneWidget);
      expect(
        find.byKey(const Key('btn_remove_signature_photo')),
        findsOneWidget,
      );
      expect(find.textContaining('KB PNG'), findsOneWidget);
      expect(
        find.descendant(of: sigCard, matching: find.byType(Image)),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('OwnerSignatureUploadSheet explains proper photo rules, internet turn-on, and shared AI quota', (tester) async {
      final quota = AiInvoiceQuota(
        customerId: 'CUST-UI-01',
        monthKey: '2026-11',
        accessType: 'LIMITED',
        isUnlimited: false,
        limit: 4,
        used: 1,
        remaining: 3,
        resetAtDisplay: '01 Dec 2026',
        isRemoteAuthoritative: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OwnerSignatureUploadSheet(
              db: db,
              initialQuota: quota,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Upload Signature Photo'), findsOneWidget);
      expect(
        find.text('3 of 4 shared AI credits remaining this month'),
        findsOneWidget,
      );
      expect(
        find.text('How to take & upload a clean signature photo'),
        findsOneWidget,
      );
      expect(
        find.textContaining('plain unlined white paper'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Turn on your Internet connection'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Supplier Management'),
        findsWidgets,
      );
      expect(find.byKey(const Key('btn_sig_pick_gallery')), findsOneWidget);
      expect(find.byKey(const Key('btn_sig_take_camera')), findsOneWidget);
      expect(find.byKey(const Key('btn_sig_process_ai')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
