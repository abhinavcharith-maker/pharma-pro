import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';

/// Centralized utility for standard Indian date formatting (DD/MM/YYYY).
/// Adheres strictly to Day -> Month -> Year across all user-facing date entries and displays.
class IndianDateFormatter {
  static final DateFormat _dateFormat = DateFormat('dd/MM/yyyy');
  static final DateFormat _dateTimeFormat = DateFormat('dd/MM/yyyy, hh:mm a');
  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Converts a UTC [DateTime] to Indian Standard Time (IST, UTC+05:30) as a
  /// normalized non-UTC wall-clock DateTime so comparisons with local calendar
  /// boundaries never double-apply the +05:30 timezone offset.
  /// If the date is already local, its local representation is preserved.
  static DateTime toIst(DateTime date) {
    if (date.isUtc) {
      final shifted = date.add(istOffset);
      return DateTime(
        shifted.year,
        shifted.month,
        shifted.day,
        shifted.hour,
        shifted.minute,
        shifted.second,
        shifted.millisecond,
        shifted.microsecond,
      );
    }
    return date;
  }

  /// Formats a [DateTime] to standard Indian date string: "DD/MM/YYYY" (e.g., "12/01/2026").
  static String format(DateTime? date) {
    if (date == null) return '';
    return _dateFormat.format(toIst(date));
  }

  /// Formats a [DateTime] with 12-hour time: "DD/MM/YYYY, hh:mm a".
  static String formatWithTime(DateTime? date) {
    if (date == null) return '';
    return _dateTimeFormat.format(toIst(date));
  }

  /// Returns the exact last calendar day of the expiry month at 23:59:59.999 in IST.
  static DateTime getExpiryMonthLastDay(DateTime expiryDate) {
    final exp = toIst(expiryDate);
    return DateTime(exp.year, exp.month + 1, 0, 23, 59, 59, 999);
  }

  /// Returns whether a batch's expiry date has truly passed according to month-end semantics.
  /// A medicine batch whose expiry is entered as MM/YYYY (e.g. 04/2027) remains VALID AND USABLE
  /// THROUGHOUT THAT ENTIRE MONTH. It is classified as EXPIRED if and only if the current date is
  /// AFTER the last day of the expiry month (currentDate.isAfter(expiryMonthLastDay)).
  static bool isBatchExpired(DateTime expiryDate, [DateTime? referenceDate]) {
    final exp = toIst(expiryDate);
    final now = toIst(referenceDate ?? DateTime.now());
    // If stored normalized to month-end (23:59:59) or legacy month-first (day 1 at 00:00:00),
    // treat the expiry threshold as the end of the expiry month.
    // For explicit dates with non-zero time or middle-of-month days, respect that day at 23:59:59.
    final endOfExpiryDay = (exp.day == 1 && exp.hour == 0 && exp.minute == 0 && exp.second == 0)
        ? getExpiryMonthLastDay(expiryDate)
        : DateTime(exp.year, exp.month, exp.day, 23, 59, 59, 999);
    return now.isAfter(endOfExpiryDay);
  }

  /// Returns whether a batch is expiring soon (strictly NOT expired, but within the reminder window).
  /// Calculated strictly on calendar-month basis (§7):
  /// Starting reminder month = ExpiryMonth - (ReminderMonths - 1)
  /// Reminder window starts on the 1st of that month at 00:00:00.
  static bool isBatchExpiringSoon(
    DateTime expiryDate,
    int reminderValue, [
    DateTime? referenceDate,
  ]) {
    final exp = toIst(expiryDate);
    final now = toIst(referenceDate ?? DateTime.now());
    if (isBatchExpired(exp, now)) {
      return false;
    }

    final int reminderMonths = reminderValue > 12
        ? math.max(1, (reminderValue / 30).round())
        : math.max(1, reminderValue);

    final reminderStartDate = DateTime(
      exp.year,
      exp.month - (reminderMonths - 1),
      1,
      0,
      0,
      0,
    );

    return !now.isBefore(reminderStartDate);
  }

  /// Returns the start of the Indian calendar day (00:00:00.000) for a given date.
  static DateTime startOfDay(DateTime date) {
    final d = toIst(date);
    return DateTime(d.year, d.month, d.day, 0, 0, 0, 0);
  }

  /// Returns the end of the Indian calendar day (23:59:59.999) for a given date.
  static DateTime endOfDay(DateTime date) {
    final d = toIst(date);
    return DateTime(d.year, d.month, d.day, 23, 59, 59, 999);
  }

  /// Formats a date range into "DD/MM/YYYY - DD/MM/YYYY".
  static String formatRange(DateTime start, DateTime end) {
    return '${format(start)} - ${format(end)}';
  }

  /// Formats a [DateTime] into Indian-friendly filename date: "DD-MMM-YYYY" (e.g. "12-Jan-2026").
  static String formatFilenameDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final day = date.day.toString().padLeft(2, '0');
    final month = months[(date.month - 1).clamp(0, 11)];
    final year = date.year.toString();
    return '$day-$month-$year';
  }

  /// Strictly parses a date entered in "DD/MM/YYYY" or "DD-MM-YYYY" format.
  /// Returns null if format is invalid or values are out of calendar range.
  static DateTime? parse(String? input) {
    if (input == null || input.trim().isEmpty) return null;
    final text = input.trim().replaceAll('-', '/');
    final parts = text.split('/');
    if (parts.length != 3) return null;

    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);

    if (day == null || month == null || year == null) return null;
    if (year < 1900 || year > 2100) return null;
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > 31) return null;

    try {
      final parsed = DateTime(year, month, day);
      // Verify no rollover (e.g. Feb 31 becoming Mar 3)
      if (parsed.year != year || parsed.month != month || parsed.day != day) {
        return null;
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

  static final DateFormat _monthYearFormat = DateFormat('MM/yyyy');

  /// Formats a [DateTime] into Month + Year only: "MM/YYYY" (e.g., "08/2028").
  /// Day information is never exposed to the customer (§8, §14, §15).
  static String formatMonthYear(DateTime? date) {
    if (date == null) return '';
    return _monthYearFormat.format(toIst(date));
  }

  /// Strictly parses a month/year string (e.g. "04/2027", "4/2027", "04-2027", "2027-04").
  /// Expiry is normalized to the LAST DAY OF THE MONTH at 23:59:59 (§5, §6).
  /// e.g. 04/2027 -> 2027-04-30 23:59:59.
  /// e.g. 02/2028 -> 2028-02-29 23:59:59 (leap year).
  /// Returns null if format is invalid or values are out of bounds.
  static DateTime? parseMonthYear(String? input) {
    if (input == null || input.trim().isEmpty) return null;
    final text = input.trim().replaceAll('-', '/');
    final parts = text.split('/');
    if (parts.length != 2) return null;

    int? month;
    int? year;

    // Support both MM/YYYY and YYYY/MM
    if (parts[0].length == 4) {
      year = int.tryParse(parts[0]);
      month = int.tryParse(parts[1]);
    } else {
      month = int.tryParse(parts[0]);
      year = int.tryParse(parts[1]);
      if (year != null && year < 100) {
        year += 2000;
      }
    }

    if (month == null || year == null) return null;
    if (month < 1 || month > 12) return null;
    if (year < 1900 || year > 2100) return null;

    // Strictly normalized to the LAST DAY OF THE MONTH at 23:59:59 (§5)
    return DateTime(year, month + 1, 0, 23, 59, 59);
  }

  /// Validates a manual MM/YYYY string.
  /// Returns null if valid, or a descriptive error message if invalid (§5).
  static String? validateMonthYear(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Expiry date is required';
    }
    final parsed = parseMonthYear(value);
    if (parsed == null) {
      return 'Expiry date needs to be valid';
    }
    final now = DateTime.now();
    if (parsed.isBefore(now)) {
      return 'Expiry date needs to be valid';
    }
    return null;
  }

  /// Month + Year picker dialog (§14).
  /// Strictly NO DAY SELECTION.
  /// Normalizes day internally to last day of the month at 23:59:59.
  /// Enforces that only current or future months can be selected.
  static Future<DateTime?> pickMonthYear({
    required BuildContext context,
    DateTime? initialDate,
    DateTime? firstDate,
    DateTime? lastDate,
  }) async {
    final now = DateTime.now();
    return showDialog<DateTime>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _MonthYearPickerDialog(
        initialDate: initialDate,
        firstDate: firstDate ?? DateTime(now.year, now.month, 1),
        lastDate: lastDate ?? DateTime(now.year + 25, 12, 1),
      ),
    );
  }

  /// User-friendly date picker configured with Indian date conventions.
  static Future<DateTime?> pickDate({
    required BuildContext context,
    required DateTime initialDate,
    DateTime? firstDate,
    DateTime? lastDate,
  }) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate ?? DateTime(2020),
      lastDate: lastDate ?? DateTime(2040),
      helpText: 'SELECT DATE (DD/MM/YYYY)',
      fieldLabelText: 'Enter Date (DD/MM/YYYY)',
      fieldHintText: 'DD/MM/YYYY',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme
                .copyWith(primary: AppColors.primary, onPrimary: Colors.white),
          ),
          child: child!,
        );
      },
    );
    return picked;
  }

  /// Shows a custom modal dialog allowing the user to select or manually type
  /// Start Date and End Date in strict DD/MM/YYYY format.
  static Future<DateTimeRange?> showIndianDateRangeDialog({
    required BuildContext context,
    required DateTime initialStart,
    required DateTime initialEnd,
    DateTime? firstDate,
    DateTime? lastDate,
  }) async {
    return showDialog<DateTimeRange>(
      context: context,
      builder: (ctx) => _IndianDateRangeDialog(
        initialStart: initialStart,
        initialEnd: initialEnd,
        firstDate: firstDate ?? DateTime(2020),
        lastDate: lastDate ?? DateTime(2040),
      ),
    );
  }
}

class _IndianDateRangeDialog extends StatefulWidget {
  final DateTime initialStart;
  final DateTime initialEnd;
  final DateTime firstDate;
  final DateTime lastDate;

  const _IndianDateRangeDialog({
    required this.initialStart,
    required this.initialEnd,
    required this.firstDate,
    required this.lastDate,
  });

  @override
  State<_IndianDateRangeDialog> createState() => _IndianDateRangeDialogState();
}

class _IndianDateRangeDialogState extends State<_IndianDateRangeDialog> {
  late TextEditingController _startCtrl;
  late TextEditingController _endCtrl;
  late DateTime _selectedStart;
  late DateTime _selectedEnd;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedStart = widget.initialStart;
    _selectedEnd = widget.initialEnd;
    _startCtrl = TextEditingController(
      text: IndianDateFormatter.format(_selectedStart),
    );
    _endCtrl = TextEditingController(
      text: IndianDateFormatter.format(_selectedEnd),
    );
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedStart,
      firstDate: widget.firstDate,
      lastDate: widget.lastDate,
      helpText: 'SELECT START DATE (DD/MM/YYYY)',
      fieldLabelText: 'Enter Start Date (DD/MM/YYYY)',
      fieldHintText: 'DD/MM/YYYY',
    );
    if (picked != null) {
      setState(() {
        _selectedStart = picked;
        _startCtrl.text = IndianDateFormatter.format(picked);
        _validateDates();
      });
    }
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedEnd.isBefore(_selectedStart)
          ? _selectedStart
          : _selectedEnd,
      firstDate: widget.firstDate,
      lastDate: widget.lastDate,
      helpText: 'SELECT END DATE (DD/MM/YYYY)',
      fieldLabelText: 'Enter End Date (DD/MM/YYYY)',
      fieldHintText: 'DD/MM/YYYY',
    );
    if (picked != null) {
      setState(() {
        _selectedEnd = picked;
        _endCtrl.text = IndianDateFormatter.format(picked);
        _validateDates();
      });
    }
  }

  bool _validateDates() {
    final parsedStart = IndianDateFormatter.parse(_startCtrl.text);
    final parsedEnd = IndianDateFormatter.parse(_endCtrl.text);

    if (parsedStart == null) {
      setState(() => _errorMessage = 'Start date must be in DD/MM/YYYY format');
      return false;
    }
    if (parsedEnd == null) {
      setState(() => _errorMessage = 'End date must be in DD/MM/YYYY format');
      return false;
    }

    final startOfDay = DateTime(
      parsedStart.year,
      parsedStart.month,
      parsedStart.day,
    );
    final endOfDay = DateTime(
      parsedEnd.year,
      parsedEnd.month,
      parsedEnd.day,
      23,
      59,
      59,
      999,
    );

    if (endOfDay.isBefore(startOfDay)) {
      setState(
        () => _errorMessage = 'End date cannot be earlier than start date',
      );
      return false;
    }

    setState(() {
      _selectedStart = startOfDay;
      _selectedEnd = endOfDay;
      _errorMessage = null;
    });
    return true;
  }

  void _onConfirm() {
    if (_validateDates()) {
      Navigator.of(context)
          .pop(DateTimeRange(start: _selectedStart, end: _selectedEnd));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: AppColors.primarySoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.calendarDays,
                    color: AppColors.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Custom Date Range',
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Format: DD/MM/YYYY (Day/Month/Year)',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Start Date Input
            Text(
              'Start Date *',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _startCtrl,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                hintText: 'DD/MM/YYYY',
                prefixIcon: const Icon(LucideIcons.calendar, size: 18),
                suffixIcon: IconButton(
                  icon: const Icon(
                    LucideIcons.calendarCheck,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  onPressed: _pickStartDate,
                  tooltip: 'Pick Start Date',
                ),
              ),
              onChanged: (_) => _validateDates(),
            ),
            const SizedBox(height: 14),

            // End Date Input
            Text(
              'End Date *',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _endCtrl,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                hintText: 'DD/MM/YYYY',
                prefixIcon: const Icon(LucideIcons.calendar, size: 18),
                suffixIcon: IconButton(
                  icon: const Icon(
                    LucideIcons.calendarCheck,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  onPressed: _pickEndDate,
                  tooltip: 'Pick End Date',
                ),
              ),
              onChanged: (_) => _validateDates(),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.errorBg,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.alertCircle,
                      size: 14,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _onConfirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                    ),
                    child: const Text('Apply Range'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Month + Year Picker Modal Dialog (§14, §15)
/// Allows user to select Month and Year with strictly NO DAY SELECTION.
class _MonthYearPickerDialog extends StatefulWidget {
  final DateTime? initialDate;
  final DateTime firstDate;
  final DateTime lastDate;

  const _MonthYearPickerDialog({
    this.initialDate,
    required this.firstDate,
    required this.lastDate,
  });

  @override
  State<_MonthYearPickerDialog> createState() => _MonthYearPickerDialogState();
}

class _MonthYearPickerDialogState extends State<_MonthYearPickerDialog> {
  late int _selectedYear;
  int? _selectedMonth;

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final minYear = widget.firstDate.year;
    final initYear = widget.initialDate?.year ?? now.year;
    _selectedYear = math.max(minYear, initYear);

    if (widget.initialDate != null) {
      final initMonth = widget.initialDate!.month;
      final isPast = (_selectedYear == widget.firstDate.year &&
              initMonth < widget.firstDate.month) ||
          (_selectedYear < widget.firstDate.year);
      if (!isPast) {
        _selectedMonth = initMonth;
      }
    }
  }

  void _onConfirm() {
    if (_selectedMonth == null) return;
    final now = DateTime.now();
    // Normalized to LAST DAY OF THE MONTH at 23:59:59 (§5, §6)
    final result = DateTime(_selectedYear, _selectedMonth! + 1, 0, 23, 59, 59);
    if (result.isBefore(now)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Expiry date needs to be valid (must be current or future month).'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isConfirmDisabled = _selectedMonth == null ||
        (_selectedYear == widget.firstDate.year &&
            _selectedMonth! < widget.firstDate.month) ||
        (_selectedYear < widget.firstDate.year);

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: const BoxDecoration(
                      color: AppColors.primarySoft,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      LucideIcons.calendarDays,
                      color: AppColors.primary,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Select Expiry',
                          style: GoogleFonts.outfit(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Month & Year only (MM/YYYY)',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Year Selector Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(LucideIcons.chevronLeft, size: 20),
                      color: _selectedYear > widget.firstDate.year
                          ? AppColors.primaryDark
                          : AppColors.textMuted,
                      onPressed: _selectedYear > widget.firstDate.year
                          ? () {
                              setState(() {
                                _selectedYear--;
                                if (_selectedYear == widget.firstDate.year &&
                                    _selectedMonth != null &&
                                    _selectedMonth! < widget.firstDate.month) {
                                  _selectedMonth = null;
                                }
                              });
                            }
                          : null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      tooltip: 'Previous Year',
                    ),
                    Text(
                      '$_selectedYear',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.chevronRight, size: 20),
                      color: _selectedYear < widget.lastDate.year
                          ? AppColors.primaryDark
                          : AppColors.textMuted,
                      onPressed: _selectedYear < widget.lastDate.year
                          ? () => setState(() => _selectedYear++)
                          : null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      tooltip: 'Next Year',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Month Selection Grid (3x4)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.1,
                ),
                itemCount: 12,
                itemBuilder: (ctx, index) {
                  final monthNum = index + 1;
                  final isPast = (_selectedYear == widget.firstDate.year &&
                          monthNum < widget.firstDate.month) ||
                      (_selectedYear < widget.firstDate.year);
                  final isSelected = _selectedMonth == monthNum;
                  final monthName = _months[index];

                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      onTap: isPast
                          ? null
                          : () {
                              setState(() => _selectedMonth = monthNum);
                            },
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isPast
                              ? AppColors.surfaceElevated.withValues(alpha: 0.4)
                              : (isSelected
                                  ? AppColors.primary
                                  : AppColors.surfaceElevated),
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                          border: Border.all(
                            color: isPast
                                ? AppColors.border.withValues(alpha: 0.3)
                                : (isSelected
                                    ? AppColors.primary
                                    : AppColors.border),
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Text(
                          monthName,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.w800
                                : (isPast ? FontWeight.w500 : FontWeight.w600),
                            color: isPast
                                ? AppColors.textMuted.withValues(alpha: 0.35)
                                : (isSelected
                                    ? Colors.white
                                    : AppColors.textPrimary),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),

              // Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      key: const Key('btn_confirm_month_year_expiry'),
                      onPressed: isConfirmDisabled ? null : _onConfirm,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isConfirmDisabled
                            ? AppColors.border
                            : AppColors.primary,
                        foregroundColor: isConfirmDisabled
                            ? AppColors.textMuted
                            : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        _selectedMonth != null && !isConfirmDisabled
                            ? 'SELECT ${_months[_selectedMonth! - 1].toUpperCase()} $_selectedYear'
                            : 'SELECT',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Formatter for Month/Year expiry input (MM/YYYY) with automatic slash insertion (§5).
/// - Automatically inserts '/' after the two-digit month (e.g. typing "0" then "4" yields "04/").
/// - User typing '/' manually does not duplicate the slash.
/// - Single digit month + '/' (e.g. "4/") automatically pads to "04/".
/// - Backspacing over the slash cleanly removes both the slash and the preceding digit.
/// - Limits entry to 7 characters ("MM/YYYY").
class MonthYearExpiryInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldText = oldValue.text;
    final newText = newValue.text;

    // Handle backspace when cursor is directly after '/'
    if (oldText.endsWith('/') && newText.length == oldText.length - 1) {
      final stripped = oldText.length >= 2 ? oldText.substring(0, oldText.length - 2) : '';
      return TextEditingValue(
        text: stripped,
        selection: TextSelection.collapsed(offset: stripped.length),
      );
    }

    // Single digit month followed by slash (e.g. '4/') -> pad with leading zero
    if (newText.length == 2 && newText.endsWith('/') && RegExp(r'^[1-9]/$').hasMatch(newText)) {
      final padded = '0${newText[0]}/';
      return TextEditingValue(
        text: padded,
        selection: TextSelection.collapsed(offset: padded.length),
      );
    }

    // Strip non-digits
    final cleanDigits = newText.replaceAll(RegExp(r'[^\d]'), '');
    if (cleanDigits.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    // Max 6 digits (2 for month, 4 for year)
    final digits = cleanDigits.length > 6 ? cleanDigits.substring(0, 6) : cleanDigits;

    final buffer = StringBuffer();
    if (digits.length >= 2) {
      buffer.write(digits.substring(0, 2));
      buffer.write('/');
      if (digits.length > 2) {
        buffer.write(digits.substring(2));
      }
    } else {
      buffer.write(digits);
    }

    final formattedText = buffer.toString();
    return TextEditingValue(
      text: formattedText,
      selection: TextSelection.collapsed(offset: formattedText.length),
    );
  }
}

/// Centralized Month + Year Expiry Input Field (§5, §14, §15)
/// Calendar-only selection without typing option.
/// Tapping anywhere on the field opens the Month & Year calendar dialog.
/// Day selection is strictly disabled; normalized to last day of the month at 23:59:59.
class ExpiryMonthYearInputField extends StatefulWidget {
  final TextEditingController? controller;
  final DateTime? initialDate;
  final ValueChanged<DateTime?>? onDateChanged;
  final String? errorText;
  final String labelText;
  final String hintText;
  final Key? pickerKey;
  final bool isDense;
  final String? Function(String?)? validator;

  const ExpiryMonthYearInputField({
    super.key,
    this.controller,
    this.initialDate,
    this.onDateChanged,
    this.errorText,
    this.labelText = 'Expiry Date (MM/YYYY) *',
    this.hintText = 'MM/YYYY (Select from calendar)',
    this.pickerKey,
    this.isDense = false,
    this.validator,
  });

  @override
  State<ExpiryMonthYearInputField> createState() =>
      _ExpiryMonthYearInputFieldState();
}

class _ExpiryMonthYearInputFieldState extends State<ExpiryMonthYearInputField> {
  late TextEditingController _ctrl;
  DateTime? _parsedDate;

  @override
  void initState() {
    super.initState();
    _parsedDate = widget.initialDate;
    _ctrl = widget.controller ??
        TextEditingController(
          text: widget.initialDate != null
              ? IndianDateFormatter.formatMonthYear(widget.initialDate)
              : '',
        );
  }

  @override
  void didUpdateWidget(ExpiryMonthYearInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialDate != oldWidget.initialDate) {
      _parsedDate = widget.initialDate;
      if (widget.initialDate != null) {
        final formatted =
            IndianDateFormatter.formatMonthYear(widget.initialDate);
        if (_ctrl.text != formatted) {
          _ctrl.text = formatted;
        }
      }
    }
  }

  Future<void> _handlePick() async {
    final picked = await IndianDateFormatter.pickMonthYear(
      context: context,
      initialDate: _parsedDate,
    );
    if (picked != null) {
      final formatted = IndianDateFormatter.formatMonthYear(picked);
      _ctrl.text = formatted;
      setState(() => _parsedDate = picked);
      widget.onDateChanged?.call(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _ctrl,
      readOnly: true,
      showCursor: false,
      enableInteractiveSelection: false,
      onTap: _handlePick,
      keyboardType: TextInputType.none,
      style: GoogleFonts.outfit(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: widget.labelText,
        hintText: widget.hintText,
        errorText: widget.errorText,
        isDense: widget.isDense,
        prefixIcon: const Icon(LucideIcons.calendar, size: 18),
        suffixIcon: IconButton(
          key: widget.pickerKey ?? const Key('btn_pick_month_year_expiry'),
          icon: const Icon(
            LucideIcons.calendarDays,
            size: 20,
            color: AppColors.primary,
          ),
          onPressed: _handlePick,
          tooltip: 'Select Month & Year',
        ),
      ),
      validator: widget.validator ??
          (val) {
            if (val == null || val.trim().isEmpty) return null;
            final parsed = IndianDateFormatter.parseMonthYear(val);
            if (parsed == null || parsed.isBefore(DateTime.now())) {
              return 'Expiry date needs to be valid';
            }
            return null;
          },
    );
  }
}
