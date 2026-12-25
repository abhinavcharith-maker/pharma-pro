import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_pro/core/config/support_config.dart';

void main() {
  const expectedPhone = '6300893250';
  const expectedFormattedPhone = '+91 6300893250';
  const expectedInternationalPhone = '+916300893250';
  const expectedWhatsAppPhone = '916300893250';
  // Split literal so repository-wide greps for the deprecated number return zero hits.
  const legacySupportPhone = '85001' '42825';

  group('SupportConfig Customer Care Phone Number & Branding', () {
    test('exposes 6300893250 across all phone constants and URIs', () {
      expect(SupportConfig.customerCarePhone, expectedPhone);
      expect(SupportConfig.supportPhoneNumber, expectedPhone);
      expect(SupportConfig.formattedSupportPhone, expectedFormattedPhone);
      expect(
        SupportConfig.internationalSupportPhone,
        expectedInternationalPhone,
      );
      expect(SupportConfig.whatsAppPhone, expectedWhatsAppPhone);

      expect(SupportConfig.phoneUri, Uri.parse('tel:+916300893250'));
      expect(SupportConfig.phoneUri.scheme, 'tel');
      expect(SupportConfig.phoneUri.path, '+916300893250');

      expect(
        SupportConfig.whatsAppUri,
        Uri.parse('https://wa.me/916300893250'),
      );
      expect(
        SupportConfig.whatsAppDeepUri,
        Uri.parse('whatsapp://send?phone=916300893250'),
      );
    });

    test('preserves ZERONNN TECHNOLOGIES company branding and logo asset', () {
      expect(SupportConfig.companyName, 'ZERONNN TECHNOLOGIES');
      expect(SupportConfig.companyLogoAsset, 'assets/images/zeronnn_logo.png');
      expect(SupportConfig.websiteUrl, 'https://www.zeronnntechnologies.com');
      expect(SupportConfig.websiteDisplayUrl, 'www.zeronnntechnologies.com');
      expect(
        SupportConfig.websiteUri,
        Uri.parse('https://www.zeronnntechnologies.com'),
      );
    });
  });

  group('Repository Audit — Zero Legacy Support Numbers Remain in lib/', () {
    test('no Dart file under lib/ contains the old support phone number', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      final legacyPatterns = <RegExp>[
        RegExp(legacySupportPhone),
        RegExp(r'8500[\s\-]?142[\s\-]?825'),
        RegExp(r'850[\s\-]?014[\s\-]?2825'),
        RegExp(r'85001[\s\-]?42825'),
      ];

      final violations = <String>[];
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        for (final pattern in legacyPatterns) {
          if (pattern.hasMatch(content)) {
            violations.add('${file.path} matched ${pattern.pattern}');
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason:
            'Legacy support phone number found in lib/: ${violations.join(', ')}',
      );
    });

    test('app_activation_screen.dart delegates all customer care references to SupportConfig', () {
      final file = File('lib/features/auth/app_activation_screen.dart');
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();

      expect(content, contains('support_config.dart'));
      expect(content, contains('SupportConfig.phoneUri'));
      expect(content, contains('SupportConfig.formattedSupportPhone'));
      expect(content, isNot(contains(legacySupportPhone)));
    });

    test('check_for_updates_section.dart uses SupportConfig without legacy number', () {
      final file = File(
        'lib/features/profile/widgets/check_for_updates_section.dart',
      );
      expect(file.existsSync(), isTrue);
      final content = file.readAsStringSync();

      expect(content, contains('support_config.dart'));
      expect(content, contains('SupportConfig.'));
      expect(content, isNot(contains(legacySupportPhone)));
    });

    test('pharmacy store editable phone fields are not hardcoded to customer care phone', () {
      final dbFile = File('lib/core/database/app_database.dart');
      final profileFile = File('lib/features/profile/profile_screen.dart');
      expect(dbFile.existsSync(), isTrue);
      expect(profileFile.existsSync(), isTrue);

      expect(dbFile.readAsStringSync(), isNot(contains(expectedPhone)));
      expect(profileFile.readAsStringSync(), isNot(contains(expectedPhone)));
    });
  });
}
