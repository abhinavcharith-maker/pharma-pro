/// Centralized configuration for the ZERONNN TECHNOLOGIES PharmaPro activation & licensing API.
class ActivationConfig {
  /// Base URL for ZERONNN TECHNOLOGIES production activation API.
  /// Production: https://zeronnntechnologies.com
  /// Development: http://localhost:3000
  /// Modifiable for automated testing or development against mock servers.
  static String baseUrl = 'https://zeronnntechnologies.com';

  /// Relative endpoint for validating customer email and mobile before activation request.
  static const String customerValidateEndpoint =
      '/api/activation/customer/validate';

  /// Relative endpoint for requesting a new or existing activation.
  static const String requestEndpoint = '/api/activation/request';

  /// Relative endpoint for verifying entered activation codes and receiving entitlements.
  static const String verifyEndpoint = '/api/activation/verify';

  /// Relative endpoint for synchronizing licensing entitlement and server time.
  static const String syncEndpoint = '/api/activation/sync';

  /// Relative endpoint for checking customer notices applicable to the current customer.
  static const String customerNoticesCheckEndpoint =
      '/api/customer-notices/check';

  /// Relative endpoint for acknowledging customer notices.
  static const String customerNoticesAcknowledgeEndpoint =
      '/api/customer-notices/acknowledge';

  /// Relative endpoint for original PharmaPro application updates (preserved).
  static const String pharmaproUpdateEndpoint = '/api/pharmapro/update';

  /// Relative endpoint for Pharma Pro Plus application updates.
  static const String pharmaproPlusUpdateEndpoint =
      '/api/pharmapro-plus/update';

  /// Application release identity tags.
  static const String pharmaproAppId = 'pharmapro';
  static const String pharmaproPlusAppId = 'pharmapro-plus';
  static const String currentAppId = pharmaproPlusAppId;

  /// Official direct download endpoints for both application releases.
  static const String pharmaproLatestApkUrl =
      'https://www.zeronnntechnologies.com/api/apps/pharmapro/latest';
  static const String pharmaproPlusLatestApkUrl =
      'https://www.zeronnntechnologies.com/api/apps/pharmapro-plus/latest';

  /// Official Zeronnn Technologies website URL.
  static const String websiteUrl = 'https://www.zeronnntechnologies.com';

  /// Application identifier sent to the activation backend.
  static const String appName = 'PharmaPro';

  /// Application version matching pubspec.yaml.
  static const String appVersion = '1.0.40';

  /// Relative endpoints for AI invoice quota & analysis.
  static const String aiApiAccessEndpoint = '/api/ai/api-access';
  static const String aiInvoiceQuotaEndpoint = '/api/ai/invoice-quota';
  static const String aiAnalyzeInvoiceEndpoint = '/api/ai/analyze-invoice';

  /// Operating system platform sent in activation requests.
  static String platform = 'android';

  /// Reasonable network timeouts for activation operations.
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration responseTimeout = Duration(seconds: 20);

  /// =========================================================================
  /// TEMPORARY DIAGNOSTIC MODE: Customer Notice Polling Interval
  /// =========================================================================
  /// For testing and proof-of-communication, the mobile app polls the Zeronnn
  /// Customer Notice API every 1 minute while the application is active in foreground.
  /// (Will be increased to ~1 hour after real-world diagnostic verification).
  static const Duration customerNoticeDiagnosticInterval = Duration(minutes: 1);

  /// Full URL for customer validation before activation request.
  static String get customerValidateUrl => '$baseUrl$customerValidateEndpoint';

  /// Full URL for activation request.
  static String get requestUrl => '$baseUrl$requestEndpoint';

  /// Full URL for activation verification.
  static String get verifyUrl => '$baseUrl$verifyEndpoint';

  /// Full URL for entitlement sync.
  static String get syncUrl => '$baseUrl$syncEndpoint';

  /// Full URL for customer notices check.
  static String get customerNoticesCheckUrl =>
      '$baseUrl$customerNoticesCheckEndpoint';

  /// Full URL for customer notices acknowledgement.
  static String get customerNoticesAcknowledgeUrl =>
      '$baseUrl$customerNoticesAcknowledgeEndpoint';

  /// Full URL for original PharmaPro update checks (preserved for backward compatibility).
  /// Canonical production endpoint: https://www.zeronnntechnologies.com/api/pharmapro/update
  static String get pharmaproUpdateUrl {
    if (baseUrl != 'https://zeronnntechnologies.com') {
      return '$baseUrl$pharmaproUpdateEndpoint';
    }
    return '$websiteUrl$pharmaproUpdateEndpoint';
  }

  /// Full URL for Pharma Pro Plus update checks.
  /// Canonical production endpoint: https://www.zeronnntechnologies.com/api/pharmapro-plus/update
  static String get pharmaproPlusUpdateUrl {
    if (baseUrl != 'https://zeronnntechnologies.com') {
      return '$baseUrl$pharmaproPlusUpdateEndpoint';
    }
    return '$websiteUrl$pharmaproPlusUpdateEndpoint';
  }

  /// Active update URL for this application (Pharma Pro Plus).
  static String get activeUpdateUrl => pharmaproPlusUpdateUrl;

  /// Full URL for effective AI API key access tier & monthly limit lookup.
  static String get aiApiAccessUrl {
    if (baseUrl != 'https://zeronnntechnologies.com') {
      return '$baseUrl$aiApiAccessEndpoint';
    }
    return '$websiteUrl$aiApiAccessEndpoint';
  }

  /// Full URL for cross-device AI invoice quota verification and recording.
  static String get aiInvoiceQuotaUrl {
    if (baseUrl != 'https://zeronnntechnologies.com') {
      return '$baseUrl$aiInvoiceQuotaEndpoint';
    }
    return '$websiteUrl$aiInvoiceQuotaEndpoint';
  }

  /// Full URL for backend AI invoice analysis fallback/relay if configured.
  static String get aiAnalyzeInvoiceUrl {
    if (baseUrl != 'https://zeronnntechnologies.com') {
      return '$baseUrl$aiAnalyzeInvoiceEndpoint';
    }
    return '$websiteUrl$aiAnalyzeInvoiceEndpoint';
  }

  /// Returns the current running platform as a lowercased string.
  static String get currentPlatform => platform;
}
