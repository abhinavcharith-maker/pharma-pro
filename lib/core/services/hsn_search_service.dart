import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';

/// Google-assisted HSN code and GST rate lookup helper for Indian pharmaceutical products.
class HsnSearchService {
  /// Builds the canonical Google search query for a medicine's HSN code and GST rate in India.
  static String buildGoogleHsnSearchQuery(String name, [String? strength]) {
    final cleanName = name.trim();
    final cleanStrength = strength?.trim() ?? '';
    final parts = <String>[
      if (cleanName.isNotEmpty) cleanName,
      if (cleanStrength.isNotEmpty) cleanStrength,
    ];
    if (parts.isEmpty) {
      return 'pharmaceutical medicine HSN code GST rate India';
    }
    return '${parts.join(' ')} HSN code GST rate India';
  }

  /// Builds the encoded Google Search URI for the medicine's HSN & GST lookup.
  static Uri buildGoogleSearchUri(String name, [String? strength]) {
    final query = buildGoogleHsnSearchQuery(name, strength);
    return Uri.parse(
      'https://www.google.com/search?q=${Uri.encodeComponent(query)}',
    );
  }

  /// Opens Google Search in the device browser to look up authentic HSN & GST rates.
  static Future<bool> performHsnGstLookup({
    required BuildContext context,
    required String name,
    String? strength,
  }) async {
    if (name.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Please enter a medicine name first to look up its HSN & GST.',
            ),
            backgroundColor: AppColors.warning,
          ),
        );
      }
      return false;
    }

    final uri = buildGoogleSearchUri(name, strength);
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) return true;

      final fallbackLaunched = await launchUrl(
        uri,
        mode: LaunchMode.platformDefault,
      );
      if (fallbackLaunched) return true;
    } catch (_) {
      // Fall through to user-friendly error message
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open browser for HSN & GST lookup. Please check your browser settings.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
    return false;
  }
}
