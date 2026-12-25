class QuantityConversionService {
  /// Formats a base-unit quantity into a clean, human-readable label.
  /// When [isSheetsSupported] is true and [unitsPerSheet] > 1, displays sheets
  /// and remaining loose units cleanly (e.g. `2 sheets`, `2 sheets + 5 units`).
  static String formatQuantity({
    required double totalUnits,
    int unitsPerSheet = 1,
    bool isSheetsSupported = false,
  }) {
    final safeUnits = totalUnits < 0 ? 0.0 : totalUnits;
    if (!isSheetsSupported || unitsPerSheet <= 1) {
      final formatted = _formatNumber(safeUnits);
      final suffix = safeUnits == 1 ? 'unit' : 'units';
      return '$formatted $suffix';
    }

    final wholeSheets = safeUnits ~/ unitsPerSheet;
    final remainder = safeUnits - (wholeSheets * unitsPerSheet);
    final hasRemainder = remainder.abs() > 0.0001;

    if (wholeSheets > 0 && hasRemainder) {
      final sheetLabel = wholeSheets == 1 ? 'sheet' : 'sheets';
      final unitLabel = (remainder - 1).abs() < 0.0001 ? 'unit' : 'units';
      return '$wholeSheets $sheetLabel + ${_formatNumber(remainder)} $unitLabel';
    }
    if (wholeSheets > 0) {
      final sheetLabel = wholeSheets == 1 ? 'sheet' : 'sheets';
      return '$wholeSheets $sheetLabel (${_formatNumber(safeUnits)} units)';
    }

    final formatted = _formatNumber(safeUnits);
    final suffix = (safeUnits - 1).abs() < 0.0001 ? 'unit' : 'units';
    return '$formatted $suffix';
  }

  /// Converts sheets + loose units into total base units.
  static double toBaseUnits({
    int sheets = 0,
    double units = 0,
    int unitsPerSheet = 1,
  }) {
    final ups = unitsPerSheet > 1 ? unitsPerSheet : 1;
    return (sheets * ups) + units;
  }

  /// Splits total base units into whole sheets and remaining units.
  static ({int sheets, double units}) splitToSheetsAndUnits({
    required double totalUnits,
    required int unitsPerSheet,
  }) {
    final safeUnits = totalUnits < 0 ? 0.0 : totalUnits;
    if (unitsPerSheet <= 1) {
      return (sheets: 0, units: safeUnits);
    }
    final sheets = safeUnits ~/ unitsPerSheet;
    final rem = safeUnits - (sheets * unitsPerSheet);
    return (sheets: sheets, units: rem < 0.0001 ? 0.0 : rem);
  }

  static String _formatNumber(double value) {
    if ((value - value.roundToDouble()).abs() < 0.0001) {
      return value.round().toString();
    }
    return value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }
}
