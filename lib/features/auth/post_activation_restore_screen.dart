import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/providers/app_providers.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/auto_backup_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';

/// Dedicated post-activation screen offering an optional data backup restore.
/// Shown immediately after successful activation or license re-activation.
/// Reuses the existing robust restore pipeline without altering the current database
/// unless backup validation succeeds.
class PostActivationRestoreScreen extends ConsumerStatefulWidget {
  const PostActivationRestoreScreen({super.key});

  @override
  ConsumerState<PostActivationRestoreScreen> createState() =>
      _PostActivationRestoreScreenState();
}

class _PostActivationRestoreScreenState
    extends ConsumerState<PostActivationRestoreScreen> {
  bool _isProcessing = false;
  String? _errorMessage;

  void _invalidateAllProviders() {
    ref.invalidate(cartProvider);
    ref.invalidate(medicinesWithStockStreamProvider);
    ref.invalidate(activeMedicinesStreamProvider);
    ref.invalidate(sellMedicinesStreamProvider);
    ref.invalidate(purchaseMedicinesStreamProvider);
    ref.invalidate(batchesForSellingStreamProvider);
    ref.invalidate(storageMedicinesStreamProvider);
    ref.invalidate(storageSectionCountsStreamProvider);
    ref.invalidate(allBatchesWithMedicineStreamProvider);
    ref.invalidate(allStandaloneExpiryRecordsStreamProvider);
    ref.invalidate(recentTenBatchesStreamProvider);
    ref.invalidate(dashboardRecentMedicinesProvider);
    ref.invalidate(recentActivitiesStreamProvider);
    ref.invalidate(businessOverviewStatsProvider);
    ref.invalidate(notificationCountsStreamProvider);
    ref.invalidate(unseenNotificationCountsStreamProvider);
    ref.invalidate(seenReminderKeysStreamProvider);
    ref.invalidate(supplierSummariesStreamProvider);
    ref.invalidate(storeSettingsStreamProvider);
    ref.invalidate(ownerSignatureStreamProvider);
    ref.invalidate(pendingAiSessionsProvider);
  }

  void _handleSkip() {
    HapticFeedback.selectionClick();
    ref.read(postActivationRestoreOfferProvider.notifier).state = false;
  }

  Future<void> _handleRestore() async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);

    try {
      final success = await service.restoreFromSelectedFile(
        allowDuringActivation: true,
      );
      if (!mounted) return;

      if (success) {
        HapticFeedback.heavyImpact();
        _invalidateAllProviders();
        final restoredSettings = await db.getSettings();
        await AutoBackupManager.configureSchedule(
          enabled: restoredSettings.autoBackupEnabled,
          intervalHours: restoredSettings.autoBackupIntervalHours,
        );

        final isPasswordEnabled = await db.isPasswordProtectionEnabled();
        final rec = await db.getRecoveryInfo();
        ref.read(passwordProtectionEnabledProvider.notifier).state =
            isPasswordEnabled;
        ref.read(recoveryInfoProvider.notifier).state = rec;

        if (mounted) {
          await showOperationSuccessDialog(
            context: context,
            title: 'Database Restored Successfully',
            subtitle: 'All medicines, inventory batches, and transactions have been successfully restored.',
          );

          if (isPasswordEnabled) {
            ref.read(authUnlockedProvider.notifier).state = false;
          } else {
            ref.read(authUnlockedProvider.notifier).state = true;
          }
          ref.read(postActivationRestoreOfferProvider.notifier).state = false;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
        showDialog<void>(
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
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            content: Text(
              _errorMessage ?? 'The selected backup file is invalid or corrupted. Your current database has been preserved intact.',
              style: GoogleFonts.inter(fontSize: 13.5),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isProcessing) {
          _handleSkip();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              physics: const BouncingScrollPhysics(),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.25),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.12),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Icon(
                        LucideIcons.database,
                        size: 36,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  Text(
                    'Restore Your Data Backup',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 10),

                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Text(
                      'If you have a PharmaPro JSON backup from a previous installation or device, you can restore all your medicines, inventory, and transaction history now.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        color: AppColors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  TactileCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.shieldCheck,
                              color: AppColors.primary,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Integrity & Password Protected',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Checksums and schema compatibility are validated before restoring. If your backup has a password, it will be automatically protected.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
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
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 28),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isProcessing ? null : _handleRestore,
                      icon: _isProcessing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              LucideIcons.uploadCloud,
                              size: 18,
                              color: Colors.white,
                            ),
                      label: Text(
                        _isProcessing
                            ? 'RESTORING BACKUP...'
                            : 'RESTORE DATA BACKUP',
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 2,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _isProcessing ? null : _handleSkip,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: BorderSide(color: AppColors.border, width: 1.2),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        'SKIP / CONTINUE',
                        style: GoogleFonts.outfit(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
