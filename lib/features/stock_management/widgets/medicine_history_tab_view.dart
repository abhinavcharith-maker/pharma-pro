import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/indian_date_formatter.dart';
import '../../../core/utils/quantity_conversion_service.dart';
import '../../../core/widgets/reusable_widgets.dart';

class MedicineHistoryTabView extends ConsumerStatefulWidget {
  const MedicineHistoryTabView({super.key});

  @override
  ConsumerState<MedicineHistoryTabView> createState() =>
      _MedicineHistoryTabViewState();
}

class _MedicineHistoryTabViewState extends ConsumerState<MedicineHistoryTabView> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounceTimer;
  String _searchQuery = '';

  final TextEditingController _historySearchController = TextEditingController();
  Timer? _historyDebounceTimer;
  String _historySearchQuery = '';
  DateTime? _historyStartDate;
  DateTime? _historyEndDate;
  int _historyLoadGeneration = 0;

  Medicine? _selectedMedicine;
  bool _isLoadingHistory = false;
  List<({Purchase purchase, PurchaseItem item, Supplier? supplier})>
      _purchaseHistory = [];
  List<({Sale sale, SaleItem item, MedicineBatch? batch})> _salesHistory = [];

  // History view tab filter (0: All, 1: Purchases, 2: Sales)
  int _mobileTabFilter = 0;

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _historyDebounceTimer?.cancel();
    _historySearchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String val) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) {
        setState(() {
          _searchQuery = val.trim().toLowerCase();
        });
      }
    });
  }

  bool get _hasHistoryFilters =>
      _historySearchQuery.trim().isNotEmpty ||
      _historyStartDate != null ||
      _historyEndDate != null;

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String get _formattedHistoryDateLabel {
    final start = _historyStartDate;
    final end = _historyEndDate;
    if (start == null && end == null) return 'All Dates';
    if (start != null && end != null) {
      if (_isSameDay(start, end)) {
        return IndianDateFormatter.format(start);
      }
      return IndianDateFormatter.formatRange(start, end);
    }
    return IndianDateFormatter.format(start ?? end!);
  }

  void _onHistorySearchChanged(String val) {
    _historyDebounceTimer?.cancel();
    setState(() {
      _historySearchQuery = val;
    });
    _historyDebounceTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) {
        _reloadSelectedMedicineHistory();
      }
    });
  }

  void _clearHistorySearch() {
    _historyDebounceTimer?.cancel();
    _historySearchController.clear();
    setState(() {
      _historySearchQuery = '';
    });
    _reloadSelectedMedicineHistory();
  }

  void _setHistoryDateRange(DateTime? start, DateTime? end) {
    HapticFeedback.selectionClick();
    setState(() {
      _historyStartDate =
          start == null ? null : DateTime(start.year, start.month, start.day);
      _historyEndDate = end == null
          ? (start == null ? null : DateTime(start.year, start.month, start.day))
          : DateTime(end.year, end.month, end.day);
    });
    _reloadSelectedMedicineHistory();
  }

  void _clearAllHistoryFilters() {
    _historyDebounceTimer?.cancel();
    _historySearchController.clear();
    setState(() {
      _historySearchQuery = '';
      _historyStartDate = null;
      _historyEndDate = null;
    });
    _reloadSelectedMedicineHistory();
  }

  Future<void> _pickHistorySingleDate() async {
    final picked = await IndianDateFormatter.pickDate(
      context: context,
      initialDate: _historyStartDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) {
      _setHistoryDateRange(picked, picked);
    }
  }

  Future<void> _pickHistoryDateRange() async {
    final now = DateTime.now();
    final picked = await IndianDateFormatter.showIndianDateRangeDialog(
      context: context,
      initialStart: _historyStartDate ?? now,
      initialEnd: _historyEndDate ?? _historyStartDate ?? now,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) {
      _setHistoryDateRange(picked.start, picked.end);
    }
  }

  Future<void> _selectMedicine(Medicine med) async {
    HapticFeedback.selectionClick();
    _historyDebounceTimer?.cancel();
    _historySearchController.clear();
    setState(() {
      _selectedMedicine = med;
      _historySearchQuery = '';
      _historyStartDate = null;
      _historyEndDate = null;
      _mobileTabFilter = 0;
      _purchaseHistory = [];
      _salesHistory = [];
    });
    await _reloadSelectedMedicineHistory();
  }

  Future<void> _reloadSelectedMedicineHistory() async {
    final med = _selectedMedicine;
    if (med == null) return;

    final gen = ++_historyLoadGeneration;
    setState(() => _isLoadingHistory = true);

    final db = ref.read(databaseProvider);
    final query = _historySearchQuery.trim();
    final limit = _hasHistoryFilters ? 200 : 20;

    try {
      final purchases = await db.getPurchaseHistoryForMedicine(
        med.id,
        limit: limit,
        startDate: _historyStartDate,
        endDate: _historyEndDate,
        query: query.isEmpty ? null : query,
      );
      final sales = await db.getSalesHistoryForMedicine(
        med.id,
        limit: limit,
        startDate: _historyStartDate,
        endDate: _historyEndDate,
        query: query.isEmpty ? null : query,
      );
      if (!mounted ||
          gen != _historyLoadGeneration ||
          _selectedMedicine?.id != med.id) {
        return;
      }
      setState(() {
        _purchaseHistory = purchases;
        _salesHistory = sales;
        _isLoadingHistory = false;
      });
    } catch (_) {
      if (mounted && gen == _historyLoadGeneration) {
        setState(() => _isLoadingHistory = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Top Search Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: SearchInputField(
            controller: _searchController,
            hintText: 'Search medicine history by name, strength...',
            onChanged: _onSearchChanged,
          ),
        ),

        // Body Content
        Expanded(
          child: _selectedMedicine == null
              ? _buildMedicineList()
              : _buildHistoryView(),
        ),
      ],
    );
  }

  // -------------------------------------------------------------
  // INITIAL STATE: RECENT 10 MEDICINES OR SEARCH OVER COMPLETE DB (§8)
  // -------------------------------------------------------------
  Widget _buildMedicineList() {
    final db = ref.watch(databaseProvider);

    if (_searchQuery.isEmpty) {
      // Stream Recent 10 Medicines by default (§8)
      return StreamBuilder<List<MedicineWithStock>>(
        stream: db.watchRecentMedicinesWithStock(limit: 10),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator(strokeWidth: 2));
          }

          final list = snapshot.data ?? [];
          if (list.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    LucideIcons.history,
                    size: 44,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No Recent Medicines',
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Use the search bar above to look up any medicine history.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(
                  children: [
                    const Icon(LucideIcons.history, size: 15, color: AppColors.primary),
                    const SizedBox(width: 6),
                    Text(
                      'Recent Medicines (Last 10)',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                  physics: const BouncingScrollPhysics(),
                  itemCount: list.length,
                  itemBuilder: (ctx, idx) {
                    final item = list[idx];
                    return _buildMedicineSelectionCard(item.medicine);
                  },
                ),
              ),
            ],
          );
        },
      );
    } else {
      // Database search across complete medicine database (§8)
      return StreamBuilder<List<MedicineWithStock>>(
        stream: db.watchSearchMedicinesWithStock(_searchQuery, limit: 50),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator(strokeWidth: 2));
          }

          final list = snapshot.data ?? [];
          if (list.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    LucideIcons.fileSearch,
                    size: 44,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No Matching Medicines Found',
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'No medicine found in database for "$_searchQuery".',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(
                  children: [
                    const Icon(LucideIcons.search, size: 15, color: AppColors.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Search Results for "$_searchQuery" (${list.length})',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                  physics: const BouncingScrollPhysics(),
                  itemCount: list.length,
                  itemBuilder: (ctx, idx) {
                    final item = list[idx];
                    return _buildMedicineSelectionCard(item.medicine);
                  },
                ),
              ),
            ],
          );
        },
      );
    }
  }

  Widget _buildMedicineSelectionCard(Medicine med) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TactileCard(
        padding: const EdgeInsets.all(14),
        onTap: () => _selectMedicine(med),
        child: Row(
          children: [
            Container(
              margin: const EdgeInsets.only(right: 10),
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: med.isPrescriptionRequired
                    ? const Color(0xFFE53935)
                    : const Color(0xFF43A047),
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    med.name,
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (med.hsnCode != null && med.hsnCode!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'HSN: ${med.hsnCode} • GST: ${med.gstPercentage?.toStringAsFixed(1) ?? "0"}%',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(
              LucideIcons.chevronRight,
              size: 18,
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------
  // MEDICINE HISTORY VIEW: RESPONSIVE SIDE-BY-SIDE (§6, §7)
  // -------------------------------------------------------------
  Widget _buildHistoryView() {
    final med = _selectedMedicine!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isWide = constraints.maxWidth >= 650;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Selected Medicine Banner with Change Button
              TactileCard(
                padding: const EdgeInsets.all(14),
                color: AppColors.primarySoft.withValues(alpha: 0.5),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.3),
                  width: 1.5,
                ),
                child: Row(
                  children: [
                    Container(
                      margin: const EdgeInsets.only(right: 10),
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: med.isPrescriptionRequired
                            ? const Color(0xFFE53935)
                            : const Color(0xFF43A047),
                        shape: BoxShape.circle,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            med.name,
                            style: GoogleFonts.outfit(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDark,
                            ),
                          ),
                          if (med.placement.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Placement: ${med.placement}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          if (med.hsnCode != null && med.hsnCode!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'HSN: ${med.hsnCode} • GST: ${med.gstPercentage?.toStringAsFixed(1) ?? "0"}%',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        _historyDebounceTimer?.cancel();
                        _historyLoadGeneration++;
                        _historySearchController.clear();
                        setState(() {
                          _selectedMedicine = null;
                          _purchaseHistory.clear();
                          _salesHistory.clear();
                          _historySearchQuery = '';
                          _historyStartDate = null;
                          _historyEndDate = null;
                          _mobileTabFilter = 0;
                          _isLoadingHistory = false;
                        });
                      },
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                        ),
                      ),
                      child: const Text('Change', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Secondary Search Bar + Date Selection Filter Bar
              _buildHistoryFilterBar(),
              const SizedBox(height: 12),

              if (_isLoadingHistory)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else ...[
                // Filter tab selector: All (Combined) | Purchases | Sales
                Center(
                  child: SegmentedButton<int>(
                    key: const Key('segmented_history_type'),
                    segments: [
                      ButtonSegment(
                        value: 0,
                        label: Text(
                          'All (${_purchaseHistory.length + _salesHistory.length})',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      ButtonSegment(
                        value: 1,
                        label: Text(
                          'Purchases (${_purchaseHistory.length})',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      ButtonSegment(
                        value: 2,
                        label: Text(
                          'Sales (${_salesHistory.length})',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                    selected: {_mobileTabFilter},
                    onSelectionChanged: (val) {
                      setState(() => _mobileTabFilter = val.first);
                    },
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                if (isWide && _mobileTabFilter == 0) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Purchase History Column (Left)
                      Expanded(
                        child: _buildPurchaseHistorySection(med),
                      ),
                      const SizedBox(width: 16),
                      // Sales History Column (Right)
                      Expanded(
                        child: _buildSalesHistorySection(med),
                      ),
                    ],
                  ),
                ] else ...[
                  if (_mobileTabFilter == 0 || _mobileTabFilter == 1) ...[
                    _buildPurchaseHistorySection(med),
                    if (_mobileTabFilter == 0) const SizedBox(height: 20),
                  ],

                  if (_mobileTabFilter == 0 || _mobileTabFilter == 2) ...[
                    _buildSalesHistorySection(med),
                  ],
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildHistoryFilterBar() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final sevenDaysAgo = today.subtract(const Duration(days: 6));
    final thirtyDaysAgo = today.subtract(const Duration(days: 29));

    final isAllDates = _historyStartDate == null && _historyEndDate == null;
    final isToday =
        _historyStartDate != null &&
        _historyEndDate != null &&
        _isSameDay(_historyStartDate!, today) &&
        _isSameDay(_historyEndDate!, today);
    final is7Days =
        _historyStartDate != null &&
        _historyEndDate != null &&
        _isSameDay(_historyStartDate!, sevenDaysAgo) &&
        _isSameDay(_historyEndDate!, today);
    final is30Days =
        _historyStartDate != null &&
        _historyEndDate != null &&
        _isSameDay(_historyStartDate!, thirtyDaysAgo) &&
        _isSameDay(_historyEndDate!, today);
    final isCustomDate = !isAllDates && !isToday && !is7Days && !is30Days;
    final isCustomSingleDay =
        isCustomDate &&
        _historyStartDate != null &&
        _historyEndDate != null &&
        _isSameDay(_historyStartDate!, _historyEndDate!);
    final isCustomRange = isCustomDate && !isCustomSingleDay;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SearchInputField(
            key: const Key('input_history_detail_search'),
            controller: _historySearchController,
            hintText: 'Search supplier, batch, invoice, or patient...',
            onChanged: _onHistorySearchChanged,
            onClear: _clearHistorySearch,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildDateFilterChip(
                chipKey: const Key('chip_history_all_dates'),
                label: 'All Dates',
                selected: isAllDates,
                onTap: () => _setHistoryDateRange(null, null),
              ),
              _buildDateFilterChip(
                chipKey: const Key('chip_history_today'),
                label: 'Today',
                selected: isToday,
                onTap: () => _setHistoryDateRange(today, today),
              ),
              _buildDateFilterChip(
                chipKey: const Key('chip_history_7days'),
                label: '7 Days',
                selected: is7Days,
                onTap: () => _setHistoryDateRange(sevenDaysAgo, today),
              ),
              _buildDateFilterChip(
                chipKey: const Key('chip_history_30days'),
                label: '30 Days',
                selected: is30Days,
                onTap: () => _setHistoryDateRange(thirtyDaysAgo, today),
              ),
              _buildDateFilterChip(
                chipKey: const Key('btn_history_single_date'),
                icon: LucideIcons.calendar,
                label: isCustomSingleDay
                    ? _formattedHistoryDateLabel
                    : 'Select Date',
                selected: isCustomSingleDay,
                onTap: _pickHistorySingleDate,
              ),
              _buildDateFilterChip(
                chipKey: const Key('btn_history_date_filter'),
                icon: LucideIcons.calendarRange,
                label: isCustomRange
                    ? _formattedHistoryDateLabel
                    : 'Date Range',
                selected: isCustomRange,
                onTap: _pickHistoryDateRange,
              ),
            ],
          ),
          if (_hasHistoryFilters) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(
                  LucideIcons.listFilter,
                  size: 13,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [
                      if (_historySearchQuery.trim().isNotEmpty)
                        'Query: "${_historySearchQuery.trim()}"',
                      if (_historyStartDate != null || _historyEndDate != null)
                        'Date: $_formattedHistoryDateLabel',
                    ].join('  •  '),
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryDark,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  key: const Key('btn_clear_history_filters'),
                  onPressed: _clearAllHistoryFilters,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Clear',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDateFilterChip({
    Key? chipKey,
    IconData? icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      key: chipKey,
      color: selected ? AppColors.primary : AppColors.background,
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13,
                  color: selected ? Colors.white : AppColors.primary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------
  // PURCHASE HISTORY SECTION (MAX 20 RECENT RECORDS §7)
  // -------------------------------------------------------------
  Widget _buildPurchaseHistorySection(Medicine med) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                LucideIcons.truck,
                size: 16,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'PURCHASE HISTORY',
              style: GoogleFonts.outfit(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: AppColors.primaryDark,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                'Recent ${_purchaseHistory.length}',
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_purchaseHistory.isEmpty)
          _buildEmptyState(
            icon: LucideIcons.packageOpen,
            message: 'No purchase records found for this medicine.',
          )
        else
          ...List.generate(_purchaseHistory.length, (idx) {
            final record = _purchaseHistory[idx];
            return _buildPurchaseRecordCard(record, med);
          }),
      ],
    );
  }

  // -------------------------------------------------------------
  // SALES HISTORY SECTION (MAX 20 RECENT RECORDS §7)
  // -------------------------------------------------------------
  Widget _buildSalesHistorySection(Medicine med) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                LucideIcons.shoppingBag,
                size: 16,
                color: AppColors.success,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'SALES HISTORY',
              style: GoogleFonts.outfit(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: AppColors.success,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                'Recent ${_salesHistory.length}',
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_salesHistory.isEmpty)
          _buildEmptyState(
            icon: LucideIcons.receiptText,
            message: 'No sales records found for this medicine.',
          )
        else
          ...List.generate(_salesHistory.length, (idx) {
            final record = _salesHistory[idx];
            return _buildSaleRecordCard(record, med);
          }),
      ],
    );
  }

  Widget _buildEmptyState({required IconData icon, required String message}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPurchaseRecordCard(
    ({Purchase purchase, PurchaseItem item, Supplier? supplier}) record,
    Medicine med,
  ) {
    final dateFormat = DateFormat('dd MMM yyyy');
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final qtyFormatted = QuantityConversionService.formatQuantity(
      totalUnits: record.item.quantity,
      unitsPerSheet: med.unitsPerSheet > 1 ? med.unitsPerSheet : 1,
      isSheetsSupported: isSheetsSupported,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TactileCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    record.supplier?.name ?? 'Direct Supplier',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  dateFormat.format(record.purchase.purchaseDate),
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'PO: ${record.purchase.invoiceNumber}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const Divider(height: 14, thickness: 0.5),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _buildInfoBadge('Batch', record.item.batchNumber),
                _buildInfoBadge(
                  'Exp',
                  IndianDateFormatter.format(record.item.expiryDate),
                ),
                _buildInfoBadge('Qty', qtyFormatted),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    'Rate: ₹${record.item.purchasePrice.toStringAsFixed(2)}${med.hsnCode != null && med.hsnCode!.isNotEmpty ? " • HSN: ${med.hsnCode}" : ""}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '₹${record.item.totalAmount.toStringAsFixed(2)}',
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryDark,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSaleRecordCard(
    ({Sale sale, SaleItem item, MedicineBatch? batch}) record,
    Medicine med,
  ) {
    final dateFormat = DateFormat('dd MMM yyyy');
    final timeFormat = DateFormat('hh:mm a');
    final isSheetsSupported = med.soldAs != 'units' && med.unitsPerSheet > 1;
    final ups = med.unitsPerSheet > 1 ? med.unitsPerSheet : 1;
    final soldBaseUnits = (record.item.unitType == 'sheets' && ups > 1)
        ? record.item.quantitySold * ups
        : record.item.quantitySold;
    final qtyFormatted = QuantityConversionService.formatQuantity(
      totalUnits: soldBaseUnits,
      unitsPerSheet: ups,
      isSheetsSupported: isSheetsSupported,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TactileCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Inv #${record.sale.invoiceNumber}',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${dateFormat.format(record.sale.saleDate)} ${timeFormat.format(record.sale.saleDate)}',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            if (record.sale.patientName != null &&
                record.sale.patientName!.trim().isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                'Customer: ${record.sale.patientName}${record.sale.patientMobile != null && record.sale.patientMobile!.isNotEmpty ? " (${record.sale.patientMobile})" : ""}',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (record.sale.doctorName != null &&
                record.sale.doctorName!.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Prescribed by: Dr. ${record.sale.doctorName}',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.primary,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const Divider(height: 14, thickness: 0.5),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _buildInfoBadge(
                  'Batch',
                  record.batch?.batchNumber ?? 'Standard',
                ),
                _buildInfoBadge(
                  'Exp',
                  record.batch != null
                      ? IndianDateFormatter.format(record.batch!.expiryDate)
                      : 'N/A',
                ),
                _buildInfoBadge('Sold', qtyFormatted),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    'Rate: ₹${record.item.unitPrice.toStringAsFixed(2)}${record.item.tax > 0 ? " • Tax: ₹${record.item.tax.toStringAsFixed(2)}" : ""}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '₹${record.item.total.toStringAsFixed(2)}',
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.success,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoBadge(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.xs),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        '$label: $value',
        style: GoogleFonts.inter(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}
