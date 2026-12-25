import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';

/// Purchase Method Selection Dialog (§6, §7)
/// Strictly offers two structured options:
/// 1. Enter Manually (Offline)
/// 2. Upload Invoice / File (Gemini AI Extraction)
class PurchaseMethodDialog extends StatelessWidget {
  final SupplierSummary supplier;
  final VoidCallback onEnterManually;
  final VoidCallback onUploadInvoice;

  // Optional legacy callbacks for backward compatibility with older tests
  final VoidCallback? onUploadJson;
  final VoidCallback? onScanReceipt;
  final VoidCallback? onUploadDocument;

  const PurchaseMethodDialog({
    super.key,
    required this.supplier,
    required this.onEnterManually,
    VoidCallback? onUploadInvoice,
    this.onUploadJson,
    this.onScanReceipt,
    this.onUploadDocument,
  }) : onUploadInvoice = onUploadInvoice ?? onUploadJson ?? onUploadDocument ?? _noop;

  static void _noop() {}

  static Future<void> show({
    required BuildContext context,
    required SupplierSummary supplier,
    required VoidCallback onEnterManually,
    VoidCallback? onUploadInvoice,
    VoidCallback? onUploadJson,
    VoidCallback? onScanReceipt,
    VoidCallback? onUploadDocument,
  }) {
    final effectiveUpload =
        onUploadInvoice ?? onUploadDocument ?? onUploadJson ?? _noop;

    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => PurchaseMethodDialog(
        supplier: supplier,
        onEnterManually: onEnterManually,
        onUploadInvoice: effectiveUpload,
        onUploadJson: onUploadJson,
        onScanReceipt: onScanReceipt,
        onUploadDocument: onUploadDocument,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: AppColors.surface,
      elevation: 6,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: const Icon(
                            LucideIcons.shoppingBag,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Add Purchase',
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20),
                    color: AppColors.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Close',
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Question / Prompt
              Text(
                'How would you like to add this purchase?',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),

              // Supplier Chip
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.truck,
                      size: 13,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        supplier.supplier.name,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // 1. ENTER MANUALLY (§6, §7)
              _buildMethodCard(
                key: const Key('btn_purchase_method_manual'),
                icon: LucideIcons.keyboard,
                iconColor: AppColors.primary,
                iconBgColor: AppColors.primarySoft,
                title: 'Enter Manually',
                description: 'Search medicines, add batches & quantities',
                onTap: () {
                  Navigator.of(context).pop();
                  onEnterManually();
                },
              ),
              const SizedBox(height: 12),

              // 2. UPLOAD INVOICE / FILE (AI Extraction)
              _buildMethodCard(
                key: const Key('btn_purchase_method_upload_invoice'),
                icon: LucideIcons.sparkles,
                iconColor: const Color(0xFF4F46E5),
                iconBgColor: const Color(0xFFEEF2FF),
                title: 'Upload Invoice / File',
                description: 'AI extraction from PDF, JPG, JPEG or PNG',
                badgeText: 'AI Invoice',
                onTap: () {
                  Navigator.of(context).pop();
                  onUploadInvoice();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMethodCard({
    required Key key,
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required String title,
    required String description,
    String? badgeText,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBgColor,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (badgeText != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: iconBgColor,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              badgeText,
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: iconColor,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
