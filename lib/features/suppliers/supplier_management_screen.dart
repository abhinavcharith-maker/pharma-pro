import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/ai_invoice_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../purchases/widgets/ai_invoice_upload_sheet.dart';
import '../purchases/widgets/purchase_method_dialog.dart';

class SupplierManagementScreen extends ConsumerStatefulWidget {
  const SupplierManagementScreen({super.key});

  @override
  ConsumerState<SupplierManagementScreen> createState() =>
      _SupplierManagementScreenState();
}

class _SupplierManagementScreenState
    extends ConsumerState<SupplierManagementScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounceTimer;
  List<SupplierSummary>? _cachedSuppliers;

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String val) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) {
        ref.read(supplierSearchQueryProvider.notifier).state = val;
      }
    });
  }

  void _showAddSupplierDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final drugLicenseCtrl = TextEditingController();
    final gstinCtrl = TextEditingController();
    final detailsCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Text(
          'Add New Supplier',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Supplier / Agency Name *',
                ),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Contact Phone Number *',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: addressCtrl,
                decoration: const InputDecoration(
                  labelText: 'Warehouse / Office Address *',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: drugLicenseCtrl,
                decoration: const InputDecoration(
                  labelText: 'Drug License Number (Optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: gstinCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'GSTIN (Optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: detailsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Notes (Optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              final phone = phoneCtrl.text.trim();
              final address = addressCtrl.text.trim();
              if (name.isEmpty || phone.isEmpty || address.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Please fill all mandatory fields.'),
                  ),
                );
                return;
              }

              final db = ref.read(databaseProvider);
              await db.addSupplier(
                name: name,
                phone: phone,
                address: address,
                details: detailsCtrl.text.trim(),
                drugLicenseNumber: drugLicenseCtrl.text.trim(),
                gstin: gstinCtrl.text.trim(),
              );

              HapticFeedback.mediumImpact();
              if (ctx.mounted) Navigator.pop(ctx);
              ref.invalidate(supplierSummariesStreamProvider);
              if (mounted) setState(() => _cachedSuppliers = null);
            },
            child: const Text('Save Supplier'),
          ),
        ],
      ),
    );
  }

  void _showEditSupplierDialog(
    BuildContext context,
    Supplier supp, [
    SupplierSummary? summary,
  ]) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final nameCtrl = TextEditingController(text: supp.name);
    final phoneCtrl = TextEditingController(text: supp.phone);
    final addressCtrl = TextEditingController(text: supp.address);
    final drugLicenseCtrl = TextEditingController(text: supp.drugLicenseNumber);
    final gstinCtrl = TextEditingController(text: supp.gstin);
    final detailsCtrl = TextEditingController(text: supp.details);
    final hasDebt = summary != null && summary.amountOwed > 0.01;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(LucideIcons.edit3, color: AppColors.primary, size: 22),
            const SizedBox(width: 8),
            Text(
              'Edit Supplier',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasDebt) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: AppColors.errorBg,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.alertCircle,
                        color: AppColors.error,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Pending Balance: ${currencyFormat.format(summary.amountOwed)}',
                              style: GoogleFonts.outfit(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.error,
                              ),
                            ),
                            Text(
                              'Pending balances cannot be directly edited. Use Pay Amount to record payments.',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      ElevatedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showPaySupplierDialog(context, summary);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'Pay Amount',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Supplier / Agency Name *',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Contact Phone Number *',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: addressCtrl,
                decoration: const InputDecoration(
                  labelText: 'Warehouse / Office Address *',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: drugLicenseCtrl,
                decoration: const InputDecoration(
                  labelText: 'Drug License Number (Optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: gstinCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'GSTIN (Optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: detailsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Notes (Optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              final phone = phoneCtrl.text.trim();
              final address = addressCtrl.text.trim();
              if (name.isEmpty || phone.isEmpty || address.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Please fill all mandatory fields.'),
                  ),
                );
                return;
              }

              final db = ref.read(databaseProvider);
              await db.updateSupplierDetails(
                id: supp.id,
                name: name,
                phone: phone,
                address: address,
                details: detailsCtrl.text.trim(),
                drugLicenseNumber: drugLicenseCtrl.text.trim(),
                gstin: gstinCtrl.text.trim(),
              );

              HapticFeedback.mediumImpact();
              if (ctx.mounted) Navigator.pop(ctx);
              ref.invalidate(supplierSummariesStreamProvider);
              if (mounted) setState(() => _cachedSuppliers = null);
              if (context.mounted) {
                await showOperationSuccessDialog(
                  context: context,
                  title: 'Supplier Updated',
                  subtitle: '$name details have been updated successfully.',
                );
              }
            },
            child: const Text('Save Changes'),
          ),
        ],
      ),
    );
  }

  void _showPaySupplierDialog(
    BuildContext context,
    SupplierSummary item, {
    VoidCallback? onPaymentSuccess,
  }) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final amountCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final supp = item.supplier;
    final pendingAmount = item.amountOwed;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                LucideIcons.banknote,
                color: AppColors.primaryDark,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Pay Supplier Pending Balance',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Supplier details and pending balance chip
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          supp.name,
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (supp.phone.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            supp.phone,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Current Amount Pending:',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMuted,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.errorBg,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.sm,
                                ),
                                border: Border.all(
                                  color: AppColors.error.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Text(
                                currencyFormat.format(pendingAmount),
                                style: GoogleFonts.outfit(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Quick fill full pending button
                  Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      onTap: () {
                        amountCtrl.text = pendingAmount.toStringAsFixed(2);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                          border: Border.all(
                            color: AppColors.primaryVibrant.withValues(
                              alpha: 0.2,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              LucideIcons.checkCheck,
                              size: 13,
                              color: AppColors.primaryDark,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Pay Full Pending (${currencyFormat.format(pendingAmount)})',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Amount to Pay field
                  TextFormField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Amount to Pay (₹) *',
                      prefixIcon: Icon(
                        LucideIcons.indianRupee,
                        size: 18,
                        color: AppColors.primaryDark,
                      ),
                      hintText: 'e.g. 500.00',
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please enter payment amount';
                      }
                      final parsed = double.tryParse(val.trim());
                      if (parsed == null) {
                        return 'Enter a valid numeric amount';
                      }
                      if (parsed <= 0) {
                        return 'Amount must be greater than ₹0.00';
                      }
                      if (parsed > pendingAmount + 0.001) {
                        return 'Cannot exceed pending balance of ${currencyFormat.format(pendingAmount)}';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),

                  // Notes / Reference field
                  TextFormField(
                    controller: notesCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Payment Notes / Reference (Optional)',
                      hintText: 'e.g. UPI Ref 12345, Cash, Cheque #09',
                      prefixIcon: Icon(LucideIcons.fileText, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final enteredAmount = double.parse(amountCtrl.text.trim());
              final notes = notesCtrl.text.trim();

              final db = ref.read(databaseProvider);
              await db.addSupplierPayment(
                supplierId: supp.id,
                supplierName: supp.name,
                amount: enteredAmount,
                notes: notes.isNotEmpty ? notes : null,
              );

              await db.logActivity(
                actionType: 'PAYMENT',
                entityType: 'supplier',
                description:
                    'Paid ${currencyFormat.format(enteredAmount)} to ${supp.name}',
              );

              HapticFeedback.mediumImpact();
              if (ctx.mounted) Navigator.pop(ctx);

              ref.invalidate(supplierSummariesStreamProvider);
              if (mounted) setState(() => _cachedSuppliers = null);
              onPaymentSuccess?.call();

              if (context.mounted) {
                final remaining = math.max(0.0, pendingAmount - enteredAmount);
                await showOperationSuccessDialog(
                  context: context,
                  title: 'Payment Recorded',
                  subtitle:
                      'Paid ${currencyFormat.format(enteredAmount)} to ${supp.name}.\nRemaining Pending: ${currencyFormat.format(remaining)}',
                );
              }
            },
            icon: const Icon(LucideIcons.checkCircle2, size: 16),
            label: const Text('Confirm Payment'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  void _showDeleteSupplierConfirmation(
    BuildContext context,
    SupplierSummary item,
  ) {
    final supp = item.supplier;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertTriangle,
              color: AppColors.error,
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delete Supplier?',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to delete "${supp.name}"?',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.2),
                ),
              ),
              child: Text(
                'Deleting this supplier will permanently delete all associated purchasing orders (${item.purchaseCount} POs) and their purchase items. Medicine inventory levels and sales records will not be altered.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.error,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final db = ref.read(databaseProvider);
              await db.deleteSupplierAndPurchases(supp.id);
              ref.invalidate(supplierSummariesStreamProvider);
              if (mounted) setState(() => _cachedSuppliers = null);
              HapticFeedback.heavyImpact();
              if (context.mounted) {
                await showOperationSuccessDialog(
                  context: context,
                  title: 'Supplier Deleted',
                  subtitle:
                      '${supp.name} and associated purchasing records were deleted.',
                  isDestructive: true,
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete Supplier'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final supplierSummariesAsync = ref.watch(supplierSummariesStreamProvider);
    final searchQuery = ref.watch(supplierSearchQueryProvider);
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(gradient: AppColors.heroGradient),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: Colors.white),
          onPressed: () => navigateToPrimarySection(ref, context, 0),
        ),
        title: Text(
          'Supplier Management',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        actions: [
          // Pending AI Invoice Sessions (unfinished AI extractions saved per supplier)
          Consumer(
            builder: (context, ref, _) {
              final pendingCount = ref
                  .watch(pendingAiSessionsProvider)
                  .maybeWhen(data: (list) => list.length, orElse: () => 0);
              return Container(
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IconButton(
                      key: const Key('btn_pending_ai_sessions'),
                      onPressed: () => _showPendingAiSessionsSheet(context),
                      icon: const Icon(
                        LucideIcons.bell,
                        color: Colors.white,
                        size: 20,
                      ),
                      tooltip: 'Pending AI Invoice Sessions',
                    ),
                    if (pendingCount > 0)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: IgnorePointer(
                          child: Container(
                            key: const Key('badge_pending_ai_sessions_count'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.warning,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              pendingCount > 99 ? '99+' : '$pendingCount',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                height: 1.0,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          Container(
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: IconButton(
              onPressed: () => _showAddSupplierDialog(context),
              icon: const Icon(
                LucideIcons.userPlus,
                color: Colors.white,
                size: 20,
              ),
              tooltip: 'Add Supplier',
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Search Field
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SearchInputField(
              controller: _searchController,
              hintText: 'Search suppliers by name, phone...',
              onChanged: _onSearchChanged,
            ),
          ),

          // Count indicator & Mode Bar (§7)
          Consumer(
            builder: (context, ref, _) {
              final isFull = ref.watch(isFullSupplierModeProvider);
              final page = ref.watch(supplierPageProvider);
              if (searchQuery.isEmpty && !isFull)
                return const SizedBox.shrink();

              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          searchQuery.isEmpty
                              ? LucideIcons.layers
                              : LucideIcons.search,
                          size: 13,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isFull
                              ? 'Full Suppliers Mode • Page ${page + 1}'
                              : 'Database Search Results',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    if (isFull)
                      InkWell(
                        onTap: () {
                          ref.read(isFullSupplierModeProvider.notifier).state =
                              false;
                          ref.read(supplierPageProvider.notifier).state = 0;
                        },
                        child: Text(
                          'Exit Full Suppliers',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),

          // Suppliers List (Smooth Animated Transition §10)
          Expanded(
            child: supplierSummariesAsync.when(
              data: (suppliers) {
                _cachedSuppliers = suppliers;
                return _buildSupplierAnimatedList(
                  suppliers: suppliers,
                  searchQuery: searchQuery,
                  currencyFormat: currencyFormat,
                  isBackgroundLoading: false,
                );
              },
              loading: () {
                if (_cachedSuppliers != null) {
                  return _buildSupplierAnimatedList(
                    suppliers: _cachedSuppliers!,
                    searchQuery: searchQuery,
                    currencyFormat: currencyFormat,
                    isBackgroundLoading: true,
                  );
                }
                return const Center(child: CircularProgressIndicator());
              },
              error: (err, _) => Center(child: Text('Error: $err')),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _navigateToNewPurchase(
    BuildContext context,
    SupplierSummary item,
  ) async {
    HapticFeedback.mediumImpact();
    await context.push('/purchases/new', extra: item);
  }

  Future<void> _showPurchaseMethodSelection(
    BuildContext context,
    SupplierSummary item,
  ) async {
    HapticFeedback.lightImpact();
    await PurchaseMethodDialog.show(
      context: context,
      supplier: item,
      onEnterManually: () => _navigateToNewPurchase(context, item),
      onUploadInvoice: () => _handleUploadInvoice(context, item),
    );
  }

  Future<void> _handleUploadInvoice(
    BuildContext context,
    SupplierSummary supplier,
  ) async {
    final db = ref.read(databaseProvider);
    var loadingDialogShown = false;

    try {
      // 1. Verify customer activation / authentication before AI access
      await AiInvoiceService.resolveCredentials(db);

      // 2. Offline-first check: AI invoice analysis requires active internet
      final isOnline = await AiInvoiceService.checkInternetConnectivity();
      if (!isOnline) {
        if (context.mounted) {
          await _showAiOfflineDialog(context, supplier);
        }
        return;
      }

      if (!context.mounted) return;
      loadingDialogShown = true;
      _showProcessingIndicatorDialog(
        context,
        'Checking AI Allowance...',
        'Verifying your monthly AI invoice quota',
      );

      final quota = await AiInvoiceService.fetchMonthlyQuota(db);

      if (!context.mounted) return;
      if (loadingDialogShown) {
        Navigator.of(context, rootNavigator: true).pop(); // dismiss loading
        loadingDialogShown = false;
      }

      final response = await AiInvoiceUploadSheet.show(
        context: context,
        supplier: supplier,
        db: db,
        initialQuota: quota,
        onSwitchToManual: () => _navigateToNewPurchase(context, supplier),
      );

      if (response == null || response.items.isEmpty || !context.mounted) {
        return;
      }

      // Persist extracted AI session immediately so the user never loses a
      // spent monthly AI quota if they leave before completing the purchase.
      final now = DateTime.now();
      final sessionId = 'ai_sess_${now.millisecondsSinceEpoch}';
      await PendingAiInvoiceSessionStore.upsertSession(
        db,
        PendingAiInvoiceSession(
          sessionId: sessionId,
          supplierId: supplier.supplier.id,
          supplierName: supplier.supplier.name,
          sourceTitle: 'AI Invoice Analysis',
          invoiceNumber: response.invoiceNumber,
          invoiceDate: response.invoiceDateTime,
          createdAt: now,
          updatedAt: now,
          serializedItems: response.items
              .map(PendingAiInvoiceSessionStore.serializeItem)
              .toList(),
        ),
      );
      ref.invalidate(pendingAiSessionsProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(purchaseMedicinesStreamProvider);

      if (!context.mounted) return;
      context.push(
        '/purchases/review',
        extra: {
          'supplier': supplier,
          'items': response.items,
          'sourceTitle': 'AI Invoice Analysis',
          'sessionId': sessionId,
          'invoiceNumber': response.invoiceNumber,
          'invoiceDate': response.invoiceDateTime,
          'sessionCreatedAt': now,
        },
      );
    } on AiInvoiceException catch (e) {
      if (!context.mounted) return;
      if (loadingDialogShown) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogShown = false;
      }
      if (e.isOffline) {
        await _showAiOfflineDialog(context, supplier);
      } else {
        _showScanErrorDialog(context, e.message);
      }
    } catch (_) {
      if (!context.mounted) return;
      if (loadingDialogShown) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogShown = false;
      }
      _showScanErrorDialog(
        context,
        'Unable to open AI invoice analysis right now. Manual purchase entry remains available.',
      );
    }
  }

  Future<void> _showPendingAiSessionsSheet(BuildContext context) async {
    final db = ref.read(databaseProvider);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (sheetCtx) {
        return Consumer(
          builder: (ctx, sheetRef, _) {
            final sessionsAsync = sheetRef.watch(pendingAiSessionsProvider);
            final navBottom = MediaQuery.viewPaddingOf(ctx).bottom;

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.82,
              ),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppRadii.xl),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    math.max(navBottom, 16.0) + 8,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                            child: const Icon(
                              LucideIcons.sparkles,
                              size: 20,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Pending AI Invoice Sessions',
                                  style: GoogleFonts.outfit(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  'Resume unfinished invoice extractions or discard them',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(LucideIcons.x, size: 20),
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1, color: AppColors.border),
                      const SizedBox(height: 12),
                      Flexible(
                        child: sessionsAsync.when(
                          loading: () => const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32),
                            child: Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                          error: (_, _) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Center(
                              child: Text(
                                'Could not load saved AI sessions.',
                                style: GoogleFonts.inter(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                          data: (sessions) {
                            if (sessions.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 28,
                                  horizontal: 12,
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        LucideIcons.bellOff,
                                        size: 36,
                                        color: AppColors.textMuted,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        'No pending AI invoice sessions',
                                        style: GoogleFonts.outfit(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Whenever you extract a supplier invoice with AI and leave before completing the purchase order, it stays saved here until finished or discarded.',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          color: AppColors.textSecondary,
                                          height: 1.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            final timeFmt = DateFormat('dd MMM, hh:mm a');
                            return ListView.separated(
                              shrinkWrap: true,
                              itemCount: sessions.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, idx) {
                                final session = sessions[idx];
                                return Container(
                                  key: ValueKey(
                                    'pending_ai_session_${session.sessionId}',
                                  ),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceElevated,
                                    borderRadius:
                                        BorderRadius.circular(AppRadii.lg),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            LucideIcons.truck,
                                            size: 16,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              session.supplierName,
                                              style: GoogleFonts.outfit(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.primarySoft,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    AppRadii.full,
                                                  ),
                                            ),
                                            child: Text(
                                              '${session.activeItemCount} items',
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.primaryDark,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '${session.matchedCount} matched • ${session.pendingCount} pending'
                                        '${session.invoiceNumber != null ? ' • Inv: ${session.invoiceNumber}' : ''}'
                                        '${session.invoiceDate != null ? ' • Bill: ${DateFormat('dd MMM yyyy').format(session.invoiceDate!)}' : ''}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Saved ${timeFmt.format(session.updatedAt)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: ElevatedButton.icon(
                                              key: ValueKey(
                                                'btn_resume_ai_session_${session.sessionId}',
                                              ),
                                              onPressed: () async {
                                                Navigator.of(sheetCtx).pop();
                                                await _resumePendingAiSession(
                                                  context,
                                                  session,
                                                );
                                              },
                                              icon: const Icon(
                                                LucideIcons.play,
                                                size: 14,
                                              ),
                                              label: const Text(
                                                'Resume Session',
                                              ),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    AppColors.primary,
                                                foregroundColor: Colors.white,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 10,
                                                    ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton.icon(
                                            key: ValueKey(
                                              'btn_discard_ai_session_${session.sessionId}',
                                            ),
                                            onPressed: () async {
                                              final confirm =
                                                  await showDialog<bool>(
                                                    context: ctx,
                                                    builder: (dCtx) => AlertDialog(
                                                      shape: RoundedRectangleBorder(
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              AppRadii.xl,
                                                            ),
                                                      ),
                                                      title: Text(
                                                        'Discard Saved Session?',
                                                        style:
                                                            GoogleFonts.outfit(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                      ),
                                                      content: Text(
                                                        'Discard the extracted AI invoice session for ${session.supplierName}? This will remove the saved list permanently.',
                                                        style:
                                                            GoogleFonts.inter(
                                                              fontSize: 13,
                                                            ),
                                                      ),
                                                      actions: [
                                                        TextButton(
                                                          onPressed: () =>
                                                              Navigator.of(
                                                                dCtx,
                                                              ).pop(false),
                                                          child: const Text(
                                                            'Cancel',
                                                          ),
                                                        ),
                                                        ElevatedButton(
                                                          onPressed: () =>
                                                              Navigator.of(
                                                                dCtx,
                                                              ).pop(true),
                                                          style: ElevatedButton.styleFrom(
                                                            backgroundColor:
                                                                AppColors.error,
                                                            foregroundColor:
                                                                Colors.white,
                                                          ),
                                                          child: const Text(
                                                            'Discard',
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                              if (confirm == true) {
                                                await PendingAiInvoiceSessionStore.discardSessionWithCleanup(
                                                  db,
                                                  session,
                                                );
                                                sheetRef.invalidate(
                                                  pendingAiSessionsProvider,
                                                );
                                              }
                                            },
                                            icon: const Icon(
                                              LucideIcons.trash2,
                                              size: 14,
                                            ),
                                            label: const Text('Discard'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: AppColors.error,
                                              side: BorderSide(
                                                color: AppColors.error
                                                    .withValues(alpha: 0.4),
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 10,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _resumePendingAiSession(
    BuildContext context,
    PendingAiInvoiceSession session,
  ) async {
    final db = ref.read(databaseProvider);
    SupplierSummary supplierSummary;
    try {
      supplierSummary = await db.getSupplierSummary(session.supplierId);
    } catch (_) {
      // Supplier was deleted — remove orphaned session instead of fabricating a
      // ghost supplier that would crash on SQLite FOREIGN KEY constraint at commit.
      await PendingAiInvoiceSessionStore.removeSession(db, session.sessionId);
      ref.invalidate(pendingAiSessionsProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Supplier "${session.supplierName}" no longer exists. Saved draft removed.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final hydratedItems = await PendingAiInvoiceSessionStore.hydrateItems(
      db,
      session,
    );
    if (!context.mounted) return;

    if (hydratedItems.isEmpty) {
      await PendingAiInvoiceSessionStore.removeSession(db, session.sessionId);
      ref.invalidate(pendingAiSessionsProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No items remained in that saved session.'),
        ),
      );
      return;
    }

    context.push(
      '/purchases/review',
      extra: {
        'supplier': supplierSummary,
        'items': hydratedItems,
        'sourceTitle': session.sourceTitle,
        'sessionId': session.sessionId,
        'invoiceNumber': session.invoiceNumber,
        'invoiceDate': session.invoiceDate,
        'sessionCreatedAt': session.createdAt,
        'stagedMedicineIds': session.stagedMedicineIds,
      },
    );
  }

  Future<void> _showAiOfflineDialog(
    BuildContext context,
    SupplierSummary supplier,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(LucideIcons.wifiOff, color: AppColors.warning, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Internet Required for AI',
                style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          'No active internet connection detected. Please turn on Wi-Fi or mobile data to use Gemini AI invoice analysis.\n\nAll offline features and manual purchase entry continue working normally without internet.',
          style: GoogleFonts.inter(fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _navigateToNewPurchase(context, supplier);
            },
            child: const Text('Enter Manually'),
          ),
          OutlinedButton.icon(
            key: const Key('btn_ai_offline_network_settings'),
            onPressed: () => AiInvoiceService.openInternetSettings(),
            icon: const Icon(LucideIcons.settings, size: 16),
            label: const Text('Network Settings'),
          ),
          ElevatedButton.icon(
            key: const Key('btn_ai_offline_retry'),
            onPressed: () {
              Navigator.of(ctx).pop();
              _handleUploadInvoice(context, supplier);
            },
            icon: const Icon(LucideIcons.refreshCw, size: 16),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }



  void _showProcessingIndicatorDialog(
    BuildContext context,
    String title,
    String message,
  ) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 18),
              Text(
                title,
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showScanErrorDialog(BuildContext context, String message) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(LucideIcons.alertCircle,
                color: AppColors.error, size: 20),
            const SizedBox(width: 8),
            Text(
              'Extraction Incomplete',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Text(
          message,
          style: GoogleFonts.inter(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _showSupplierDetailSheet(
    BuildContext context,
    SupplierSummary item,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SupplierDetailModalSheet(
        item: item,
        db: ref.read(databaseProvider),
        onEdit: () => _showEditSupplierDialog(context, item.supplier, item),
        onDelete: () => _showDeleteSupplierConfirmation(context, item),
        onPay: _showPaySupplierDialog,
        onPurchase: (summary) =>
            _showPurchaseMethodSelection(context, summary),
      ),
    );
  }

  Widget _buildSupplierAnimatedList({
    required List<SupplierSummary> suppliers,
    required String searchQuery,
    required NumberFormat currencyFormat,
    required bool isBackgroundLoading,
  }) {
    final isFull = ref.watch(isFullSupplierModeProvider);
    final page = ref.watch(supplierPageProvider);
    final showFooter = searchQuery.isEmpty;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 140),
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position:
                Tween<Offset>(
                  begin: const Offset(0.0, 0.015),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          ),
        );
      },
      child: suppliers.isEmpty
          ? EmptyStateView(
              key: ValueKey('supp_empty_$searchQuery'),
              icon: LucideIcons.truck,
              title: 'No Suppliers Found',
              description: searchQuery.isNotEmpty
                  ? 'No supplier matching "$searchQuery".'
                  : 'Add suppliers to track purchase orders, invoices, and payment balances.',
              actionLabel: 'Add First Supplier',
              onAction: () => _showAddSupplierDialog(context),
            )
          : Column(
              key: ValueKey('supp_col_${searchQuery}_${suppliers.length}'),
              children: [
                if (isBackgroundLoading)
                  const SizedBox(
                    height: 2,
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                Builder(
                  builder: (context) {
                    final totalPendingAll = suppliers.fold<double>(
                      0.0,
                      (sum, s) => sum + s.amountOwed,
                    );
                    final totalInvoicedAll = suppliers.fold<double>(
                      0.0,
                      (sum, s) => sum + s.totalPurchased,
                    );
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: totalPendingAll > 0.01
                              ? const Color(0xFFFEF2F2)
                              : AppColors.surface,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(
                            color: totalPendingAll > 0.01
                                ? const Color(0xFFFECACA)
                                : AppColors.border,
                          ),
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    totalPendingAll > 0.01
                                        ? LucideIcons.alertCircle
                                        : LucideIcons.checkCircle2,
                                    size: 15,
                                    color: totalPendingAll > 0.01
                                        ? AppColors.error
                                        : AppColors.success,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Total Pending: ${currencyFormat.format(totalPendingAll)}',
                                    style: GoogleFonts.outfit(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: totalPendingAll > 0.01
                                          ? AppColors.error
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              'Invoiced: ${currencyFormat.format(totalInvoicedAll)}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                    physics: const BouncingScrollPhysics(),
                    itemCount: suppliers.length + (showFooter ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (showFooter && index == suppliers.length) {
                        if (!isFull) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 24),
                            child: TactileCard(
                              onTap: () {
                                HapticFeedback.mediumImpact();
                                ref
                                        .read(
                                          isFullSupplierModeProvider.notifier,
                                        )
                                        .state =
                                    true;
                                ref.read(supplierPageProvider.notifier).state =
                                    0;
                              },
                              color: AppColors.primarySoft,
                              padding: const EdgeInsets.symmetric(
                                vertical: 14,
                                horizontal: 16,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      LucideIcons.truck,
                                      size: 18,
                                      color: AppColors.primaryDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'View Full Suppliers',
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        } else {
                          return Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 24),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    if (page > 0)
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.lightImpact();
                                            ref
                                                    .read(
                                                      supplierPageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                page - 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronLeft,
                                            size: 16,
                                          ),
                                          label: Text('Page $page'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (page > 0 && suppliers.length >= 100)
                                      const SizedBox(width: 10),
                                    if (suppliers.length >= 100)
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          onPressed: () {
                                            HapticFeedback.mediumImpact();
                                            ref
                                                    .read(
                                                      supplierPageProvider
                                                          .notifier,
                                                    )
                                                    .state =
                                                page + 1;
                                          },
                                          icon: const Icon(
                                            LucideIcons.chevronRight,
                                            size: 16,
                                          ),
                                          label: const Text('Next (+100)'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.primary,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                TextButton.icon(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    ref
                                            .read(
                                              isFullSupplierModeProvider
                                                  .notifier,
                                            )
                                            .state =
                                        false;
                                    ref
                                            .read(supplierPageProvider.notifier)
                                            .state =
                                        0;
                                  },
                                  icon: const Icon(
                                    LucideIcons.logOut,
                                    size: 15,
                                    color: AppColors.textSecondary,
                                  ),
                                  label: Text(
                                    'Exit Full Suppliers',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                      }

                      final item = suppliers[index];
                      final supp = item.supplier;
                      final hasDebt = item.amountOwed > 0.01;

                      return RepaintBoundary(
                        key: ValueKey(supp.id),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TactileCard(
                            padding: const EdgeInsets.all(16),
                            onTap: () =>
                                _showSupplierDetailSheet(context, item),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            supp.name,
                                            style: GoogleFonts.outfit(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              const Icon(
                                                LucideIcons.phone,
                                                size: 12,
                                                color: AppColors.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                supp.phone,
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (supp.address.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Row(
                                              children: [
                                                const Icon(
                                                  LucideIcons.mapPin,
                                                  size: 12,
                                                  color: AppColors.textMuted,
                                                ),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    supp.address,
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      color:
                                                          AppColors.textMuted,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primarySoft,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
                                        ),
                                      ),
                                      child: Text(
                                        '${item.purchaseCount} POs',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primaryDark,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                const Divider(height: 1),
                                const SizedBox(height: 12),

                                // Financial Overview Row
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Total Invoiced',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              currencyFormat.format(
                                                item.totalPurchased,
                                              ),
                                              style: GoogleFonts.outfit(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Amount Paid',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              currencyFormat.format(
                                                item.amountPaid,
                                              ),
                                              style: GoogleFonts.outfit(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.success,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            'Amount Pending',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerRight,
                                            child: Text(
                                              currencyFormat.format(
                                                item.amountOwed,
                                              ),
                                              style: GoogleFonts.outfit(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                color: hasDebt
                                                    ? AppColors.error
                                                    : AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                const Divider(height: 1),
                                const SizedBox(height: 8),
                                Wrap(
                                  alignment: WrapAlignment.end,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    ElevatedButton.icon(
                                      key: ValueKey(
                                        'btn_supplier_card_purchase_${supp.id}',
                                      ),
                                      onPressed: () =>
                                          _showPurchaseMethodSelection(context, item),
                                      icon: const Icon(
                                        LucideIcons.shoppingBag,
                                        size: 13,
                                      ),
                                      label: const Text('Purchase'),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.primarySoft,
                                        foregroundColor: AppColors.primaryDark,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        textStyle: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (hasDebt)
                                      ElevatedButton.icon(
                                        onPressed: () => _showPaySupplierDialog(
                                          context,
                                          item,
                                        ),
                                        icon: const Icon(
                                          LucideIcons.banknote,
                                          size: 13,
                                        ),
                                        label: const Text('Pay'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.primary,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          textStyle: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    OutlinedButton.icon(
                                      onPressed: () => _showEditSupplierDialog(
                                        context,
                                        supp,
                                        item,
                                      ),
                                      icon: const Icon(
                                        LucideIcons.edit2,
                                        size: 13,
                                      ),
                                      label: const Text('Edit'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppColors.primaryDark,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        textStyle: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          _showDeleteSupplierConfirmation(
                                            context,
                                            item,
                                          ),
                                      icon: const Icon(
                                        LucideIcons.trash2,
                                        size: 13,
                                        color: AppColors.error,
                                      ),
                                      label: const Text(
                                        'Delete',
                                        style: TextStyle(
                                          color: AppColors.error,
                                        ),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppColors.error,
                                        side: BorderSide(
                                          color: AppColors.error.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        textStyle: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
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
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

// -----------------------------------------------------------------------------
// SUPPLIER DETAIL MODAL SHEET & TRANSACTION LEDGER
// -----------------------------------------------------------------------------

sealed class _SupplierLedgerEntry {
  DateTime get date;
}

class _PurchaseLedgerEntry extends _SupplierLedgerEntry {
  final Purchase purchase;
  _PurchaseLedgerEntry(this.purchase);
  @override
  DateTime get date => purchase.purchaseDate;
}

class _PaymentLedgerEntry extends _SupplierLedgerEntry {
  final SupplierPayment payment;
  _PaymentLedgerEntry(this.payment);
  @override
  DateTime get date => payment.paymentDate;
}

class _SupplierDetailModalSheet extends StatefulWidget {
  final SupplierSummary item;
  final AppDatabase db;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final void Function(
    BuildContext context,
    SupplierSummary item, {
    VoidCallback? onPaymentSuccess,
  })
  onPay;
  final void Function(SupplierSummary item) onPurchase;

  const _SupplierDetailModalSheet({
    required this.item,
    required this.db,
    required this.onEdit,
    required this.onDelete,
    required this.onPay,
    required this.onPurchase,
  });

  @override
  State<_SupplierDetailModalSheet> createState() =>
      _SupplierDetailModalSheetState();
}

class _SupplierDetailModalSheetState extends State<_SupplierDetailModalSheet> {
  late SupplierSummary _currentSummary;
  List<Purchase> _purchases = [];
  List<SupplierPayment> _payments = [];
  bool _isLoading = true;
  int _selectedFilter = 0; // 0: All, 1: Purchases, 2: Payments
  StreamSubscription? _dbUpdatesSub;

  @override
  void initState() {
    super.initState();
    _currentSummary = widget.item;
    _loadData();
    _dbUpdatesSub = widget.db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            widget.db.suppliers,
            widget.db.purchases,
            widget.db.supplierPayments,
          ]),
        )
        .listen((_) {
          if (mounted) {
            _loadData();
          }
        });
  }

  @override
  void dispose() {
    _dbUpdatesSub?.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final suppId = widget.item.supplier.id;
      final summary = await widget.db.getSupplierSummary(suppId);
      final purchases = await widget.db.getPurchasesForSupplier(suppId);
      final payments = await widget.db.getPaymentsForSupplier(suppId);
      if (mounted) {
        setState(() {
          _currentSummary = summary;
          _purchases = purchases;
          _payments = payments;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final supp = _currentSummary.supplier;
    final hasPending = _currentSummary.amountOwed > 0.01;

    // Build filtered entries
    final List<_SupplierLedgerEntry> entries;
    if (_selectedFilter == 1) {
      entries = _purchases.map((p) => _PurchaseLedgerEntry(p)).toList();
    } else if (_selectedFilter == 2) {
      entries = _payments.map((p) => _PaymentLedgerEntry(p)).toList();
    } else {
      entries = [
        ..._purchases.map((p) => _PurchaseLedgerEntry(p)),
        ..._payments.map((p) => _PaymentLedgerEntry(p)),
      ]..sort((a, b) => b.date.compareTo(a.date));
    }

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16)),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      supp.name,
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const Icon(
                          LucideIcons.phone,
                          size: 13,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          supp.phone,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Icon(
                          LucideIcons.mapPin,
                          size: 13,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            supp.address,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(
                      LucideIcons.edit2,
                      size: 18,
                      color: AppColors.primaryDark,
                    ),
                    tooltip: 'Edit Supplier',
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onEdit();
                    },
                  ),
                  IconButton(
                    icon: const Icon(
                      LucideIcons.trash2,
                      size: 18,
                      color: AppColors.error,
                    ),
                    tooltip: 'Delete Supplier',
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onDelete();
                    },
                  ),
                  IconButton(
                    icon: const Icon(
                      LucideIcons.x,
                      size: 20,
                      color: AppColors.textSecondary,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ],
          ),
          if ((supp.drugLicenseNumber != null && supp.drugLicenseNumber!.isNotEmpty) ||
              (supp.gstin != null && supp.gstin!.isNotEmpty) ||
              (supp.details != null && supp.details!.isNotEmpty)) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (supp.drugLicenseNumber != null && supp.drugLicenseNumber!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      'D.L. No: ${supp.drugLicenseNumber}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                if (supp.gstin != null && supp.gstin!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      'GSTIN: ${supp.gstin}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                if (supp.details != null && supp.details!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      'Notes: ${supp.details}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),

          // Financial Summary Cards
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Total Invoiced',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                            maxLines: 1,
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              currencyFormat.format(
                                _currentSummary.totalPurchased,
                              ),
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            'Amount Paid',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                            maxLines: 1,
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.center,
                            child: Text(
                              currencyFormat.format(_currentSummary.amountPaid),
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.success,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'Amount Pending',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                            maxLines: 1,
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              currencyFormat.format(_currentSummary.amountOwed),
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: hasPending
                                    ? AppColors.error
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (hasPending) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        widget.onPay(
                          context,
                          _currentSummary,
                          onPaymentSuccess: _loadData,
                        );
                      },
                      icon: const Icon(LucideIcons.banknote, size: 16),
                      label: Text(
                        'PAY AMOUNT (Pending: ${currencyFormat.format(_currentSummary.amountOwed)})',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('btn_supplier_purchase_order'),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onPurchase(_currentSummary);
                    },
                    icon: const Icon(LucideIcons.shoppingBag, size: 16),
                    label: const Text('PURCHASE'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      textStyle: GoogleFonts.outfit(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('btn_supplier_download_report'),
                        onPressed: () async {
                          try {
                            final savedPath =
                                await BackupExportService(widget.db)
                                    .downloadSupplierPurchaseReportPdf(
                                      supplier: supp,
                                    );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Supplier report saved: $savedPath',
                                  ),
                                  backgroundColor: AppColors.success,
                                ),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unable to save report: ${e.toString().replaceAll("Exception: ", "")}',
                                  ),
                                  backgroundColor: AppColors.error,
                                ),
                              );
                            }
                          }
                        },
                        icon: const Icon(LucideIcons.fileDown, size: 15),
                        label: const Text('DOWNLOAD REPORT'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          side: const BorderSide(color: AppColors.primary),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.md),
                          ),
                          textStyle: GoogleFonts.outfit(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const Key('btn_supplier_print_report'),
                        onPressed: () async {
                          try {
                            await BackupExportService(widget.db)
                                .printSupplierPurchaseReportPdf(supplier: supp);
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unable to print report: ${e.toString().replaceAll("Exception: ", "")}',
                                  ),
                                  backgroundColor: AppColors.error,
                                ),
                              );
                            }
                          }
                        },
                        icon: const Icon(LucideIcons.printer, size: 15),
                        label: const Text('PRINT REPORT'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.md),
                          ),
                          textStyle: GoogleFonts.outfit(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Ledger Header with Filter Tabs
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Supplier Ledger',
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildFilterTab(
                        0,
                        'All (${_purchases.length + _payments.length})',
                      ),
                      const SizedBox(width: 4),
                      _buildFilterTab(1, 'Purchases (${_purchases.length})'),
                      const SizedBox(width: 4),
                      _buildFilterTab(2, 'Payments (${_payments.length})'),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Transactions List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            LucideIcons.fileText,
                            size: 36,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _selectedFilter == 2
                                ? 'No Standalone Payments Recorded'
                                : _selectedFilter == 1
                                ? 'No Purchases Yet'
                                : 'No Ledger Entries Yet',
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    itemCount: entries.length,
                    itemBuilder: (ctx, i) {
                      final entry = entries[i];
                      if (entry is _PurchaseLedgerEntry) {
                        final p = entry.purchase;
                        final purchaseHasDebt = p.amountOwed > 0.01;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TactileCard(
                            padding: const EdgeInsets.all(12),
                            onTap: () {
                              showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (sheetCtx) =>
                                    _PurchaseDetailModalSheet(
                                      purchase: p,
                                      supplier: supp,
                                      db: widget.db,
                                    ),
                              );
                            },
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.primarySoft,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'PURCHASE',
                                              style: GoogleFonts.inter(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.primaryDark,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              p.invoiceNumber,
                                              style: GoogleFonts.outfit(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            DateFormat('dd MMM yyyy')
                                                .format(p.purchaseDate),
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Text(
                                            'Paid: ${currencyFormat.format(p.amountPaid)}',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: AppColors.success,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Text(
                                            'Pending: ${currencyFormat.format(p.amountOwed)}',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: purchaseHasDebt
                                                  ? AppColors.error
                                                  : AppColors.textMuted,
                                              fontWeight: purchaseHasDebt
                                                  ? FontWeight.w700
                                                  : FontWeight.normal,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      currencyFormat.format(p.totalAmount),
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                    const Icon(
                                      LucideIcons.chevronRight,
                                      size: 15,
                                      color: AppColors.textMuted,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      } else if (entry is _PaymentLedgerEntry) {
                        final pmt = entry.payment;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TactileCard(
                            padding: const EdgeInsets.all(12),
                            onTap: () {
                              showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (sheetCtx) =>
                                    SupplierPaymentReceiptModalSheet(
                                      payment: pmt,
                                      supplier: supp,
                                      remainingPending:
                                          _currentSummary.amountOwed,
                                      db: widget.db,
                                    ),
                              );
                            },
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.successBg,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'PAYMENT',
                                              style: GoogleFonts.inter(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.success,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Ref: SP-${pmt.id.toString().padLeft(5, '0')}',
                                              style: GoogleFonts.outfit(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            IndianDateFormatter.format(
                                              pmt.paymentDate,
                                            ),
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        pmt.notes != null &&
                                                pmt.notes!.isNotEmpty
                                            ? pmt.notes!
                                            : 'Payment towards pending balance',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '+ ${currencyFormat.format(pmt.amount)}',
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.success,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      LucideIcons.receipt,
                                      size: 15,
                                      color: AppColors.success,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterTab(int index, String label) {
    final isSelected = _selectedFilter == index;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _selectedFilter = index);
      },
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: Border.all(
            color: isSelected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// PURCHASE ORDER DETAIL MODAL SHEET (RECEIPT PRINT & DOWNLOAD)
// -----------------------------------------------------------------------------

class _PurchaseDetailModalSheet extends StatefulWidget {
  final Purchase purchase;
  final Supplier supplier;
  final AppDatabase db;

  const _PurchaseDetailModalSheet({
    required this.purchase,
    required this.supplier,
    required this.db,
  });

  @override
  State<_PurchaseDetailModalSheet> createState() =>
      _PurchaseDetailModalSheetState();
}

class _PurchaseDetailModalSheetState extends State<_PurchaseDetailModalSheet> {
  bool _isPrinting = false;
  bool _isDownloading = false;

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);
    try {
      final store = await widget.db.getSettings();
      final items = await widget.db.getPurchaseItemsWithMedicine(
        widget.purchase.id,
      );
      final service = BackupExportService(widget.db);
      await service.printPurchaseReceiptPdf(
        store: store,
        supplier: widget.supplier,
        purchase: widget.purchase,
        items: items,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _handleDownload() async {
    setState(() => _isDownloading = true);
    try {
      final store = await widget.db.getSettings();
      final items = await widget.db.getPurchaseItemsWithMedicine(
        widget.purchase.id,
      );
      final service = BackupExportService(widget.db);
      final savedPath = await service.downloadPurchaseReceiptPdf(
        store: store,
        supplier: widget.supplier,
        purchase: widget.purchase,
        items: items,
      );
      if (mounted) {
        final filename = savedPath.split('/').last;
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Completed',
          subtitle: 'Receipt saved successfully.\nFile: $filename',
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Receipt could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  static Widget _buildDetailRow(
    String label,
    String value, {
    bool isBold = false,
    bool isHighlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight ? AppColors.primaryDark : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: isHighlight ? AppColors.primaryDark : AppColors.textPrimary,
                fontWeight: isBold ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showPurchaseItemDetails(BuildContext context, PurchaseItemWithMedicine row) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final isRx = row.medicine.isPrescriptionRequired;
    final isSheets =
        row.medicine.soldAs != 'units' && row.medicine.unitsPerSheet > 1;
    final numSheets =
        isSheets ? row.item.quantity / row.medicine.unitsPerSheet : 0.0;
    final sheetsStr = isSheets
        ? (numSheets % 1 == 0
            ? '${numSheets.toInt()}'
            : numSheets.toStringAsFixed(1))
        : '-';
    final batchNum =
        row.item.batchNumber.isNotEmpty ? row.item.batchNumber : 'N/A';
    final expiryStr = IndianDateFormatter.formatMonthYear(row.item.expiryDate);
    final hsn = (row.medicine.hsnCode != null && row.medicine.hsnCode!.isNotEmpty)
        ? row.medicine.hsnCode!
        : 'N/A';
    final gstStr = row.medicine.gstPercentage != null
        ? '${row.medicine.gstPercentage!.toStringAsFixed(0)}%'
        : '0%';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        actionsPadding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    row.medicine.strength.isNotEmpty
                        ? '${row.medicine.name} ${row.medicine.strength}'
                        : row.medicine.name,
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 18, color: AppColors.textSecondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            if (isRx) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFEF4444)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.alertCircle, size: 13, color: Color(0xFFB91C1C)),
                    const SizedBox(width: 4),
                    Text(
                      'H1 DRUG / PRESCRIPTION REQUIRED',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB91C1C),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        content: Container(
          width: double.maxFinite,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              _buildDetailRow('Batch Number', batchNum),
              _buildDetailRow('Expiry Date', expiryStr),
              _buildDetailRow('HSN Code', hsn),
              _buildDetailRow('GST %', gstStr),
              _buildDetailRow('Quantity (Units)', '${row.item.quantity.toInt()} units'),
              _buildDetailRow('Quantity (Sheets)', isSheets ? '$sheetsStr sheets' : '-'),
              _buildDetailRow('Unit Price', currencyFormat.format(row.item.purchasePrice)),
              _buildDetailRow('Sheet Price', isSheets ? currencyFormat.format(row.item.purchasePrice * row.medicine.unitsPerSheet) : '-'),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              _buildDetailRow('Line Total', currencyFormat.format(row.item.totalAmount), isBold: true, isHighlight: true),
            ],
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final dateFormat = DateFormat('dd MMM yyyy');
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16)),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Invoice #${widget.purchase.invoiceNumber}',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${dateFormat.format(widget.purchase.purchaseDate)} • ${widget.supplier.name}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  LucideIcons.x,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Items list
          Expanded(
            child: FutureBuilder<List<PurchaseItemWithMedicine>>(
              future: widget.db.getPurchaseItemsWithMedicine(
                widget.purchase.id,
              ),
              builder: (ctx, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snapshot.data ?? [];
                return ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  itemCount: items.length + 2,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Purchased Medicines (${items.length})',
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    }
                    if (index == items.length + 1) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 16),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(
                              color: AppColors.primaryVibrant.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Total PO Amount:',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.totalAmount,
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Amount Paid:',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppColors.success,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.amountPaid,
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.success,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              const Divider(height: 1),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Amount Pending:',
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.amountOwed,
                                    ),
                                    style: GoogleFonts.outfit(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: widget.purchase.amountOwed > 0.01
                                          ? AppColors.error
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final row = items[index - 1];
                    final isSheets =
                        row.medicine.soldAs != 'units' &&
                        row.medicine.unitsPerSheet > 1;
                    final numSheets = isSheets
                        ? row.item.quantity / row.medicine.unitsPerSheet
                        : 0.0;
                    final sheetsStr = isSheets
                        ? (numSheets % 1 == 0
                              ? '${numSheets.toInt()}'
                              : numSheets.toStringAsFixed(1))
                        : '-';
                    final expStr = IndianDateFormatter.formatMonthYear(
                      row.item.expiryDate,
                    );
                    final batchStr = row.item.batchNumber.isNotEmpty
                        ? row.item.batchNumber
                        : '-';
                    final medTitle = row.medicine.strength.isNotEmpty
                        ? '${row.medicine.name} ${row.medicine.strength}'
                        : row.medicine.name;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          onTap: () => _showPurchaseItemDetails(context, row),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        medTitle,
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      currencyFormat.format(
                                        row.item.totalAmount,
                                      ),
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isSheets
                                      ? 'Batch: $batchStr • Exp: $expStr\nUnits: ${row.item.quantity.toInt()} • Sheets: $sheetsStr • Unit Price: ${currencyFormat.format(row.item.purchasePrice)} • Sheet Price: ${currencyFormat.format(row.item.purchasePrice * row.medicine.unitsPerSheet)}'
                                      : 'Batch: $batchStr • Exp: $expStr\nUnits: ${row.item.quantity.toInt()} • Sheets: - • Unit Price: ${currencyFormat.format(row.item.purchasePrice)} • Sheet Price: -',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),

          // Action buttons: Print above Download
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isPrinting ? null : _handlePrint,
              icon: _isPrinting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.printer, size: 18),
              label: Text(
                _isPrinting ? 'Opening Print Dialog...' : 'Print Receipt',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isDownloading ? null : _handleDownload,
              icon: _isDownloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.download, size: 18),
              label: Text(
                _isDownloading ? 'Downloading...' : 'Download Receipt (PDF)',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryDark,
                side: const BorderSide(color: AppColors.primary),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// SUPPLIER PAYMENT RECEIPT MODAL SHEET (PRINT & DOWNLOAD)
// -----------------------------------------------------------------------------

class SupplierPaymentReceiptModalSheet extends StatefulWidget {
  final SupplierPayment payment;
  final Supplier? supplier;
  final double? remainingPending;
  final AppDatabase db;

  const SupplierPaymentReceiptModalSheet({
    super.key,
    required this.payment,
    this.supplier,
    this.remainingPending,
    required this.db,
  });

  @override
  State<SupplierPaymentReceiptModalSheet> createState() =>
      _SupplierPaymentReceiptModalSheetState();
}

class _SupplierPaymentReceiptModalSheetState
    extends State<SupplierPaymentReceiptModalSheet> {
  bool _isPrinting = false;
  bool _isDownloading = false;
  Supplier? _resolvedSupplier;
  double _resolvedPending = 0.0;

  @override
  void initState() {
    super.initState();
    _resolvedSupplier = widget.supplier;
    _resolvedPending = widget.remainingPending ?? 0.0;
    if (_resolvedSupplier == null || widget.remainingPending == null) {
      _loadDetails();
    }
  }

  Future<void> _loadDetails() async {
    try {
      final summary = await widget.db.getSupplierSummary(
        widget.payment.supplierId,
      );
      if (mounted) {
        setState(() {
          _resolvedSupplier ??= summary.supplier;
          if (widget.remainingPending == null) {
            _resolvedPending = summary.amountOwed;
          }
        });
      }
    } catch (_) {}
  }

  Supplier get _activeSupplier =>
      _resolvedSupplier ??
      widget.supplier ??
      Supplier(
        id: widget.payment.supplierId,
        name: widget.payment.supplierName,
        phone: '',
        address: '',
        details: null,
        createdAt: widget.payment.createdAt,
      );

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);
    try {
      final store = await widget.db.getSettings();
      final service = BackupExportService(widget.db);
      await service.printSupplierPaymentReceiptPdf(
        store: store,
        supplier: _activeSupplier,
        payment: widget.payment,
        remainingPending: _resolvedPending,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _handleDownload() async {
    setState(() => _isDownloading = true);
    try {
      final store = await widget.db.getSettings();
      final service = BackupExportService(widget.db);
      final savedPath = await service.downloadSupplierPaymentReceiptPdf(
        store: store,
        supplier: _activeSupplier,
        payment: widget.payment,
        remainingPending: _resolvedPending,
      );
      if (mounted) {
        final filename = savedPath.split('/').last;
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Completed',
          subtitle: 'Payment receipt saved to Downloads:\n$filename',
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Payment receipt could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16)),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Payment Receipt',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Ref: SP-${widget.payment.id.toString().padLeft(5, '0')} • ${IndianDateFormatter.format(widget.payment.paymentDate)}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  LucideIcons.x,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Receipt details container
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Paid To Card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Paid To Supplier',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _activeSupplier.name,
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_activeSupplier.phone.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.phone,
                                size: 12,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _activeSupplier.phone,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (_activeSupplier.address.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.mapPin,
                                size: 12,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  _activeSupplier.address,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Date & Time Breakdown Card (PART 2)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Payment Date',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  const Icon(
                                    LucideIcons.calendar,
                                    size: 13,
                                    color: AppColors.primary,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    IndianDateFormatter.format(
                                      widget.payment.paymentDate,
                                    ),
                                    style: GoogleFonts.outfit(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 32,
                          color: AppColors.border,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Payment Time',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  const Icon(
                                    LucideIcons.clock,
                                    size: 13,
                                    color: AppColors.primary,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    DateFormat('HH:mm').format(
                                      IndianDateFormatter.toIst(
                                        widget.payment.paymentDate,
                                      ),
                                    ),
                                    style: GoogleFonts.outfit(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Amount Card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.successBg,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: AppColors.success.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Payment Amount Recorded',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.success,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          currencyFormat.format(widget.payment.amount),
                          style: GoogleFonts.outfit(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: AppColors.success,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Remaining Pending Balance: ${currencyFormat.format(_resolvedPending)}',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _resolvedPending > 0.01
                                ? AppColors.error
                                : AppColors.success,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Notes card if available
                  if (widget.payment.notes != null &&
                      widget.payment.notes!.isNotEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Notes / Reference',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.payment.notes!,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Action buttons: Print above Download
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isPrinting ? null : _handlePrint,
              icon: _isPrinting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.printer, size: 18),
              label: Text(
                _isPrinting ? 'Opening Print Dialog...' : 'Print Receipt',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isDownloading ? null : _handleDownload,
              icon: _isDownloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.download, size: 18),
              label: Text(
                _isDownloading ? 'Downloading...' : 'Download Receipt (PDF)',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryDark,
                side: const BorderSide(color: AppColors.primary),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
