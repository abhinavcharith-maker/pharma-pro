import 'package:intl/intl.dart';

class CurrencyUtils {
  static final NumberFormat _indianCurrency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  /// Formats any number into standard Indian Rupee format, e.g. ₹1,50,000.00
  static String format(num? value) {
    if (value == null) return '₹0.00';
    return _indianCurrency.format(value);
  }

  /// Returns the configured NumberFormat instance.
  static NumberFormat get formatter => _indianCurrency;
}

/// Alias maintained for screens importing [CurrencyFormatter].
class CurrencyFormatter {
  static String format(num? value) => CurrencyUtils.format(value);
  static NumberFormat get formatter => CurrencyUtils.formatter;
}
