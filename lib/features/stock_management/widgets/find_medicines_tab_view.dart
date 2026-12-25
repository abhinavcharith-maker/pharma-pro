import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/data/medicine_catalogue.dart';
import '../../../core/providers/app_providers.dart';

class FindMedicinesTabView extends ConsumerStatefulWidget {
  final void Function(CatalogueMedicine medicine) onAddMedicine;

  const FindMedicinesTabView({super.key, required this.onAddMedicine});

  @override
  ConsumerState<FindMedicinesTabView> createState() =>
      _FindMedicinesTabViewState();
}

class _FindMedicinesTabViewState extends ConsumerState<FindMedicinesTabView> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _debounceTimer;

  static const int _pageSize = 100;
  int _currentPage = 1;
  int _totalCount = 0;
  List<CatalogueMedicine> _medicines = [];
  bool _isLoading = true;

  String _currentQuery = '';
  String? _selectedCategory;
  String? _selectedSubcategory;

  @override
  void initState() {
    super.initState();
    _loadPage(1);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPage(int page) async {
    setState(() => _isLoading = true);
    final db = ref.read(databaseProvider);
    final offset = (page - 1) * _pageSize;

    try {
      final res = await db.getCatalogMedicinesPaged(
        query: _currentQuery,
        category: _selectedCategory,
        subcategory: _selectedSubcategory,
        limit: _pageSize,
        offset: offset,
      );

      if (mounted) {
        setState(() {
          _currentPage = page;
          _medicines = res.items;
          _totalCount = res.totalCount;
          _isLoading = false;
        });
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      }
    } catch (_) {
      // In-memory fallback if database table not ready yet
      final filtered = searchMedicineCatalogue(
        _currentQuery,
        category: _selectedCategory,
        subcategory: _selectedSubcategory,
        limit: 2500,
      );
      final source = filtered.isNotEmpty
          ? filtered
          : kCanonicalDefaultMedicineCatalogue.where((m) {
              if (_selectedCategory != null && m.category != _selectedCategory)
                return false;
              if (_selectedSubcategory != null &&
                  m.subcategory != _selectedSubcategory)
                return false;
              return true;
            }).toList();

      final slice = source.skip(offset).take(_pageSize).toList();
      if (mounted) {
        setState(() {
          _currentPage = page;
          _medicines = slice;
          _totalCount = source.length;
          _isLoading = false;
        });
      }
    }
  }

  void _onSearchChanged(String val) {
    _debounceTimer?.cancel();
    final query = val.trim();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      _currentQuery = query;
      _loadPage(1);
    });
  }

  void _onCategorySelected(String category) {
    _debounceTimer?.cancel();
    setState(() {
      if (category == 'All' || _selectedCategory == category) {
        _selectedCategory = null;
        _selectedSubcategory = null;
      } else {
        _selectedCategory = category;
        _selectedSubcategory = null;
      }
    });
    _loadPage(1);
  }

  void _onSubcategorySelected(String subcategory) {
    _debounceTimer?.cancel();
    setState(() {
      if (_selectedSubcategory == subcategory) {
        _selectedSubcategory = null;
      } else {
        _selectedSubcategory = subcategory;
      }
    });
    _loadPage(1);
  }

  int get _totalPages => math.max(1, (_totalCount / _pageSize).ceil());

  List<String> get _availableSubcategories {
    if (_selectedCategory != null &&
        kCatalogueCategoryHierarchy.containsKey(_selectedCategory)) {
      return kCatalogueCategoryHierarchy[_selectedCategory!]!;
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // -------------------------------------------------------------
        // SEARCH INPUT (DATABASE-DRIVEN SEARCH §20, §21)
        // -------------------------------------------------------------
        RepaintBoundary(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            color: AppColors.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _searchController,
                  textCapitalization: TextCapitalization.words,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText:
                        'Search 2,000+ medicines (name, molecule, brand)...',
                    hintStyle: GoogleFonts.inter(
                      fontSize: 13.5,
                      color: AppColors.textMuted,
                    ),
                    prefixIcon: const Icon(
                      LucideIcons.search,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(
                              LucideIcons.x,
                              size: 16,
                              color: AppColors.textMuted,
                            ),
                            onPressed: () {
                              _searchController.clear();
                              _onSearchChanged('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    filled: true,
                    fillColor: AppColors.surfaceElevated,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      borderSide: const BorderSide(
                        color: AppColors.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Category Pills for fast browsing (§19)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    children: kCatalogueCategories.map((cat) {
                      final isSelected =
                          (_selectedCategory == cat) ||
                          (_selectedCategory == null && cat == 'All');
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          label: Text(cat),
                          selected: isSelected,
                          onSelected: (_) => _onCategorySelected(cat),
                          selectedColor: AppColors.primary,
                          backgroundColor: AppColors.surfaceElevated,
                          labelStyle: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isSelected
                                ? Colors.white
                                : AppColors.textSecondary,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.full),
                            side: BorderSide(
                              color: isSelected
                                  ? AppColors.primary
                                  : AppColors.border,
                              width: 1,
                            ),
                          ),
                          showCheckmark: false,
                        ),
                      );
                    }).toList(),
                  ),
                ),

                // Subcategory Pills (Visible when category is selected §19)
                if (_availableSubcategories.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            label: const Text('All Subcategories'),
                            selected: _selectedSubcategory == null,
                            onSelected: (_) => _onSubcategorySelected(''),
                            selectedColor: AppColors.cyanVibrant,
                            backgroundColor: AppColors.surfaceElevated,
                            labelStyle: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: _selectedSubcategory == null
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _selectedSubcategory == null
                                  ? Colors.white
                                  : AppColors.textSecondary,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 1,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadii.full,
                              ),
                              side: BorderSide(
                                color: _selectedSubcategory == null
                                    ? AppColors.cyanVibrant
                                    : AppColors.border,
                                width: 1,
                              ),
                            ),
                            showCheckmark: false,
                          ),
                        ),
                        ..._availableSubcategories.map((subcat) {
                          final isSubSelected = _selectedSubcategory == subcat;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: FilterChip(
                              label: Text(subcat),
                              selected: isSubSelected,
                              onSelected: (_) => _onSubcategorySelected(subcat),
                              selectedColor: AppColors.cyanVibrant,
                              backgroundColor: AppColors.surfaceElevated,
                              labelStyle: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: isSubSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isSubSelected
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 1,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.full,
                                ),
                                side: BorderSide(
                                  color: isSubSelected
                                      ? AppColors.cyanVibrant
                                      : AppColors.border,
                                  width: 1,
                                ),
                              ),
                              showCheckmark: false,
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // -------------------------------------------------------------
        // SEARCH RESULTS HEADER & PAGINATION INFO (§20)
        // -------------------------------------------------------------
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _currentQuery.isNotEmpty
                      ? 'Matches for "$_currentQuery" ($_totalCount found)'
                      : (_selectedSubcategory != null
                            ? '$_selectedSubcategory ($_totalCount)'
                            : (_selectedCategory != null
                                  ? '$_selectedCategory ($_totalCount)'
                                  : 'All Medicines ($_totalCount)')),
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Max 100 / page',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),

        // -------------------------------------------------------------
        // RESULTS LIST (MAX 100 RECORDS PER PAGE §20)
        // -------------------------------------------------------------
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _medicines.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        LucideIcons.searchX,
                        size: 40,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No matches found in catalog',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Try adjusting your search query or selected subcategory.',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  controller: _scrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  physics: const BouncingScrollPhysics(),
                  itemCount: _medicines.length + 1,
                  separatorBuilder: (_, index) => SizedBox(
                    height: (index == _medicines.length - 1) ? 14 : 8,
                  ),
                  itemBuilder: (context, index) {
                    if (index == _medicines.length) {
                      return _buildPaginationBar();
                    }
                    final med = _medicines[index];
                    return _buildCatalogueMedicineCard(med);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPaginationBar() {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final startIdx = _totalCount == 0 ? 0 : (_currentPage - 1) * _pageSize + 1;
    final endIdx = math.min(_currentPage * _pageSize, _totalCount);

    return Container(
      margin: EdgeInsets.only(top: 4, bottom: 16 + bottomInset),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Previous button
          ElevatedButton.icon(
            onPressed: (_currentPage > 1 && !_isLoading)
                ? () => _loadPage(_currentPage - 1)
                : null,
            icon: const Icon(LucideIcons.chevronLeft, size: 16),
            label: const Text('Previous'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.surfaceElevated,
              foregroundColor: AppColors.primary,
              disabledForegroundColor: AppColors.textMuted,
              disabledBackgroundColor: AppColors.surfaceElevated.withValues(
                alpha: 0.5,
              ),
              elevation: 0,
              minimumSize: const Size(96, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
                side: const BorderSide(color: AppColors.border),
              ),
            ),
          ),

          // Page info
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Page $_currentPage of $_totalPages',
                    style: GoogleFonts.outfit(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '$startIdx-$endIdx of $_totalCount',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Next button
          ElevatedButton.icon(
            onPressed: (_currentPage < _totalPages && !_isLoading)
                ? () => _loadPage(_currentPage + 1)
                : null,
            icon: const Icon(LucideIcons.chevronRight, size: 16),
            label: const Text('Next'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.surfaceElevated,
              foregroundColor: AppColors.primary,
              disabledForegroundColor: AppColors.textMuted,
              disabledBackgroundColor: AppColors.surfaceElevated.withValues(
                alpha: 0.5,
              ),
              elevation: 0,
              minimumSize: const Size(96, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
                side: const BorderSide(color: AppColors.border),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogueMedicineCard(CatalogueMedicine med) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
        boxShadow: AppShadows.soft,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Icon
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: const Center(
              child: Icon(
                LucideIcons.pill,
                size: 20,
                color: AppColors.primaryDark,
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Medicine Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Medicine Name
                Text(
                  med.displayName,
                  style: GoogleFonts.outfit(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),

                // Generic Name / Dosage Form
                if (med.genericName.trim().isNotEmpty &&
                    med.genericName.trim().toLowerCase() !=
                        med.name.trim().toLowerCase())
                  Text(
                    med.genericName,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                else if (med.dosageForm.isNotEmpty)
                  Text(
                    med.dosageForm,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                const SizedBox(height: 6),

                // Packaging & Metadata Chips (HSN, GST, Rx / OTC)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        med.unitsPerSheet > 1
                            ? 'Strip of ${med.unitsPerSheet} ${med.baseUnit}s'
                            : (med.dosageForm.toLowerCase() ==
                                      med.baseUnit.toLowerCase()
                                  ? med.dosageForm
                                  : '${med.dosageForm} (${med.baseUnit})'),
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (med.hsnCode != null && med.hsnCode!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadii.xs),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'HSN: ${med.hsnCode}',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    if (med.gstPercentage != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadii.xs),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'GST ${(med.gstPercentage! % 1 == 0) ? med.gstPercentage!.toInt() : med.gstPercentage}%',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: med.isPrescriptionRequired
                            ? AppColors.warning.withValues(alpha: 0.12)
                            : AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                      ),
                      child: Text(
                        med.isPrescriptionRequired ? 'Rx / Sched H' : 'OTC',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: med.isPrescriptionRequired
                              ? AppColors.warning
                              : AppColors.primaryDark,
                        ),
                      ),
                    ),
                    if (med.brand.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.cyanVibrant.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadii.xs),
                        ),
                        child: Text(
                          med.brand,
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.cyanVibrant,
                          ),
                        ),
                      ),
                    if (med.subcategory.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(AppRadii.xs),
                        ),
                        child: Text(
                          med.subcategory,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // ADD Action Button (§22)
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: () => widget.onAddMedicine(med),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                elevation: 0,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(LucideIcons.plus, size: 15),
              label: Text(
                'ADD',
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
