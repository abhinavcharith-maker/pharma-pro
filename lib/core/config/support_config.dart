/// Centralized customer support, care, and company branding configuration
/// for ZERONNN TECHNOLOGIES / Pharma Pro Plus.
class SupportConfig {
  const SupportConfig._();

  /// Official company name.
  static const String companyName = 'ZERONNN TECHNOLOGIES';

  /// Official company logo asset path displayed in Support & Information.
  static const String companyLogoAsset = 'assets/images/zeronnn_logo.png';

  /// Official company website URL.
  static const String websiteUrl = 'https://www.zeronnntechnologies.com';

  /// Display-friendly company website domain.
  static const String websiteDisplayUrl = 'www.zeronnntechnologies.com';

  /// Country calling code (without leading '+') for India.
  static const String countryCode = '91';

  /// Official 10-digit Customer Care / Support phone number.
  static const String customerCarePhone = '6300893250';

  /// Alias for [customerCarePhone].
  static const String supportPhoneNumber = customerCarePhone;

  /// Human-readable formatted Customer Care phone number (`+91 6300893250`).
  static const String formattedSupportPhone = '+91 6300893250';

  /// E.164 international phone number (`+916300893250`) used for `tel:` links.
  static const String internationalSupportPhone = '+91$customerCarePhone';

  /// Digits-only international number (`916300893250`) used for WhatsApp URLs.
  static const String whatsAppPhone = '$countryCode$customerCarePhone';

  /// URI to initiate a direct phone call to Customer Care (`tel:+916300893250`).
  static Uri get phoneUri => Uri.parse('tel:$internationalSupportPhone');

  /// Standard WhatsApp web/app URI (`https://wa.me/916300893250`).
  static Uri get whatsAppUri => Uri.parse('https://wa.me/$whatsAppPhone');

  /// Direct native WhatsApp deep-link URI (`whatsapp://send?phone=916300893250`).
  static Uri get whatsAppDeepUri =>
      Uri.parse('whatsapp://send?phone=$whatsAppPhone');

  /// Official website URI.
  static Uri get websiteUri => Uri.parse(websiteUrl);
}
