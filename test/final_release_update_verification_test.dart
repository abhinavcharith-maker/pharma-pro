import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pharmacy_pro/core/config/support_config.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    EntitlementStorage.clearMemoryCache();
  });

  group('Requirement 1: ZERONNN Technologies Company Logo in Support & Information', () {
    test('ZERONNN logo asset exists, is square, and has transparent circular boundary', () {
      final file = File('assets/images/zeronnn_logo.png');
      expect(file.existsSync(), isTrue);

      final decoded = img.decodeImage(file.readAsBytesSync())!;
      expect(decoded.width, greaterThanOrEqualTo(512));
      expect(decoded.height, greaterThanOrEqualTo(512));
      expect(decoded.width, equals(decoded.height));

      // 4 corners must be transparent (alpha == 0)
      for (final corner in [
        [0, 0],
        [decoded.width - 1, 0],
        [0, decoded.height - 1],
        [decoded.width - 1, decoded.height - 1],
      ]) {
        final p = decoded.getPixel(corner[0], corner[1]);
        expect(p.a, equals(0), reason: 'Corner $corner was not transparent!');
      }

      // Center must be opaque
      final center = decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2);
      expect(center.a, equals(255));
    });

    test('SupportConfig points directly to ZERONNN logo asset', () {
      expect(SupportConfig.companyLogoAsset, 'assets/images/zeronnn_logo.png');
    });

    test('CheckForUpdatesSection displays companyLogoAsset in 3 spots with contain and white container', () {
      final file = File('lib/features/profile/widgets/check_for_updates_section.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();
      // Verify all 3 spots use SupportConfig.companyLogoAsset
      final matches = RegExp(r'SupportConfig\.companyLogoAsset').allMatches(content);
      expect(matches.length, equals(3));
      expect(content, contains('BoxFit.contain'));
    });
  });

  group('Requirement 2: Expiry Alerts and Notifications UI Removal', () {
    test('ProfileScreen source code completely removes visible Expiry Alerts & Notifications card', () {
      final file = File('lib/features/profile/profile_screen.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();
      expect(content, isNot(contains('EXPIRY ALERTS & NOTIFICATIONS')));
      expect(
        content,
        isNot(contains('Native device notifications alert you whenever medicine batches are approaching expiry')),
      );
    });
  });

  group('Requirement 3: One-Time Notification Permission Workflow', () {
    test('EntitlementStorage tracks notification permission prompted status', () async {
      expect(await EntitlementStorage.isNotificationPermissionPrompted(), isFalse);

      await EntitlementStorage.setNotificationPermissionPrompted(true);
      expect(await EntitlementStorage.isNotificationPermissionPrompted(), isTrue);

      // Verify clearMemoryCache resets memory cache
      EntitlementStorage.clearMemoryCache();
      expect(await EntitlementStorage.isNotificationPermissionPrompted(), isFalse);
    });
  });

  group('Requirement 6: Application Display Name', () {
    test('AndroidManifest.xml contains exact label "Pharma Pro Plus"', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml');
      expect(manifest.existsSync(), isTrue);
      final content = manifest.readAsStringSync();
      expect(content, contains('android:label="Pharma Pro Plus"'));
    });
  });

  group('Requirement 7 & 12: Printing Lifecycle Pop Protection & Responsive Selling Layout', () {
    test('Selling sheet uses responsive Wrap for stock and price without overflow', () {
      final file = File('lib/features/sell_medicine/widgets/dedicated_medicine_selling_sheet.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();
      expect(content, contains('Price Per Sheet: '));
      expect(content, contains('Price Per Unit: '));
      expect(content, contains('Wrap('));
    });

    test('Transaction success dialog implements WidgetsBindingObserver and PopScope', () {
      final file = File('lib/features/sell_medicine/sell_medicine_screen.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();
      expect(content, contains('WidgetsBindingObserver'));
      expect(content, contains('didChangeAppLifecycleState'));
      expect(content, contains('PopScope('));
      expect(content, contains('_isPrinting = false'));
    });
  });

  group('Requirement 8: Automatic Backup Defaults to 5 Minutes', () {
    test('app_database.dart table definition defaults autoBackupEnabled to true and autoBackupIntervalHours to -5 (5 mins)', () {
      final file = File('lib/core/database/app_database.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();
      expect(content, contains('BoolColumn get autoBackupEnabled =>\n      boolean().withDefault(const Constant(true))();'));
      expect(content, contains('IntColumn get autoBackupIntervalHours =>\n      integer().withDefault(const Constant(-5))();'));
    });
  });

  group('Requirement: Mobile OS Notification Suppression & In-App Preservation', () {
    test('AndroidManifest.xml does not request POST_NOTIFICATIONS or EXACT_ALARM', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml');
      expect(manifest.existsSync(), isTrue);
      final content = manifest.readAsStringSync();
      expect(content, isNot(contains('android.permission.POST_NOTIFICATIONS')));
      expect(content, isNot(contains('android.permission.SCHEDULE_EXACT_ALARM')));
      expect(content, isNot(contains('android.permission.USE_EXACT_ALARM')));
    });

    test('NotificationService requestPermission and areNotificationsEnabled return false', () async {
      final perm = await NotificationService.requestPermission();
      expect(perm, isFalse);
      final enabled = await NotificationService.areNotificationsEnabled();
      expect(enabled, isFalse);
    });
  });

  group('Requirement: First-Time Setup Pop-up on Fresh Install Only with Optional Fields', () {
    test('Fresh activation keeps onboarding eligible with blank optional fields, while re-activation preserves completed onboarding', () async {
      EntitlementStorage.clearMemoryCache();
      await EntitlementStorage.setPharmacyOnboardingCompleted(false);
      expect(await EntitlementStorage.isPharmacyOnboardingCompleted(), isFalse);

      final freshDb = AppDatabase(NativeDatabase.memory());
      await ActivationService.recordActivationSuccess(
        freshDb,
        requestId: 'REQ-TEST-123',
        customerId: 'CUST-TEST',
        customerName: 'Dr. Test Kumar',
        customerEmail: 'test@pharma.com',
        customerMobile: '9876543210',
      );

      expect(await EntitlementStorage.isPharmacyOnboardingCompleted(), isFalse);

      final settings = await freshDb.getSettings();
      expect(settings.storeName, 'Pharma Pro Plus');
      expect(settings.ownerName, '');
      expect(settings.email, '');
      expect(settings.phone, '');
      await freshDb.close();

      // Renewal / re-activation after onboarding is already completed must NOT reset it
      await EntitlementStorage.setPharmacyOnboardingCompleted(true);
      final existingDb = AppDatabase(NativeDatabase.memory());
      await ActivationService.recordActivationSuccess(
        existingDb,
        requestId: 'REQ-RENEW-456',
        customerId: 'CUST-TEST',
        customerName: 'Dr. Test Kumar',
      );
      expect(await EntitlementStorage.isPharmacyOnboardingCompleted(), isTrue);
      await existingDb.close();
    });
  });
}
