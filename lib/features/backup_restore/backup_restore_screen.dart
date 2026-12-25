import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:drift/drift.dart' show Value;

import '../../core/database/app_database.dart';
import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/auto_backup_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/external_backup_service.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';

class BackupRestoreScreen extends ConsumerStatefulWidget {
  final String? initialBackupPath;
  final String? initialBackupFileName;

  const BackupRestoreScreen({
    super.key,
    this.initialBackupPath,
    this.initialBackupFileName,
  });

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  bool _isProcessing = false;
  bool _isAutoBackupRunning = false;
  String? _pendingExternalPath;
  String? _pendingExternalFileName;

  @override
  void initState() {
    super.initState();
    _pendingExternalPath = widget.initialBackupPath;
    _pendingExternalFileName = widget.initialBackupFileName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingExternalPath != null && _pendingExternalPath!.isNotEmpty) {
        _handleExternalFileRestore(
          _pendingExternalPath!,
          _pendingExternalFileName,
        );
      }
    });
  }

  @override
  void didUpdateWidget(BackupRestoreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialBackupPath != null &&
        widget.initialBackupPath!.isNotEmpty &&
        widget.initialBackupPath != oldWidget.initialBackupPath) {
      _pendingExternalPath = widget.initialBackupPath;
      _pendingExternalFileName = widget.initialBackupFileName;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pendingExternalPath != null && _pendingExternalPath!.isNotEmpty) {
          _handleExternalFileRestore(
            _pendingExternalPath!,
            _pendingExternalFileName,
          );
        }
      });
    }
  }


  Future<void> _handleManualBackup() async {
    setState(() => _isProcessing = true);
    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);

    try {
      final path = await service.createAndShareBackup();
      HapticFeedback.heavyImpact();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup exported & shared! ($path)'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleRestore() async {
    final db = ref.read(databaseProvider);
    final lic = await LicenseManager.checkLicense(db);
    if (!lic.isAccessPermitted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Backup restore is disabled. An active license or trial is required.',
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    if (!mounted) return;

    // Confirmation dialog before restore (§31)
    final confirm = await showDialog<bool>(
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
            Text(
              'Restore Database Backup?',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Restoring a backup will atomically replace your current local database with the contents of the backup file.',
              style: TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: const Text(
                'WARNING:\nAny transactions created after this backup date will be overwritten. Schema version and file integrity checksum will be strictly verified before applying.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.error,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Select File & Restore'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _isProcessing = true);
    final service = BackupExportService(db);

    try {
      final success = await service.restoreFromSelectedFile();
      if (success) {
        HapticFeedback.heavyImpact();

        // Invalidate all Riverpod providers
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
            if (mounted) context.go('/');
          } else {
            ref.read(authUnlockedProvider.notifier).state = true;
            if (mounted) context.go('/');
          }
        }
      }
    } catch (e, st) {
      debugPrint('Restore error: $e\n$st');
      if (mounted) {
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
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            content: Text(
              e is FormatException
                  ? e.message
                  : 'The selected backup file is corrupted or incomplete.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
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
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleExternalFileRestore(
    String filePath,
    String? fileName,
  ) async {
    _pendingExternalPath = null;
    _pendingExternalFileName = null;
    final db = ref.read(databaseProvider);

    setState(() => _isProcessing = true);
    Map<String, dynamic> parsedData;
    String content;
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        throw const FormatException(
          'The selected backup file could not be found.',
        );
      }
      content = await file.readAsString();
      parsedData = await BackupExportService.decodeAndVerifyInIsolate(content);
    } catch (e, st) {
      debugPrint('External backup validation error: $e\n$st');
      // Always clear the pending external intent on invalid/missing file so
      // password lock and license activation overlays are never permanently bypassed.
      if (mounted) {
        ref.read(incomingBackupIntentProvider.notifier).state = null;
      }
      ExternalBackupService.clearPendingBackup();
      if (mounted) {
        setState(() => _isProcessing = false);
        await showDialog(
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
                  'Invalid Backup File',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            content: Text(
              e is FormatException
                  ? e.message
                  : 'This file is not a valid PharmaPro backup.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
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
      return;
    }

    if (!mounted) {
      ExternalBackupService.clearPendingBackup();
      return;
    }
    setState(() => _isProcessing = false);

    final resolvedFileName =
        fileName ?? filePath.split(Platform.pathSeparator).last;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.refreshCw,
              color: AppColors.primaryDark,
              size: 24,
            ),
            const SizedBox(width: 8),
            Text(
              'Confirm Restore',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Verified backup: "$resolvedFileName"',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            Container(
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
                    '• Medicines: ${parsedData['medicines']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Batches: ${parsedData['batches']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Sales Invoices: ${parsedData['sales']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Purchase Orders: ${parsedData['purchases']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  if (parsedData['exportedAt'] != null)
                    Text(
                      '• Backup Date: ${parsedData['exportedAt']}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                'WARNING: Restoring will overwrite existing tables with data from this file. This action cannot be undone.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.error,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Restore & Overwrite'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      ref.read(incomingBackupIntentProvider.notifier).state = null;
      ExternalBackupService.clearPendingBackup();
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final service = BackupExportService(db);
      await service.restoreFromJsonContent(content);
      HapticFeedback.heavyImpact();

      _invalidateAllProviders();
      final restoredSettings = await db.getSettings();
      await AutoBackupManager.configureSchedule(
        enabled: restoredSettings.autoBackupEnabled,
        intervalHours: restoredSettings.autoBackupIntervalHours,
      );
      ref.read(incomingBackupIntentProvider.notifier).state = null;
      ExternalBackupService.clearPendingBackup();

      try {
        if (filePath.contains('incoming_backups')) {
          final tempF = File(filePath);
          if (await tempF.exists()) await tempF.delete();
        }
      } catch (_) {}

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
          if (mounted) context.go('/');
        } else {
          ref.read(authUnlockedProvider.notifier).state = true;
          if (mounted) context.go('/');
        }
      }
    } catch (e, st) {
      debugPrint('Restore execution error: $e\n$st');
      if (mounted) {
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
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            content: Text(
              e is FormatException
                  ? e.message
                  : 'Database restore failed: ${e.toString().replaceAll("Exception: ", "")}',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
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
        ref.read(incomingBackupIntentProvider.notifier).state = null;
        setState(() => _isProcessing = false);
      }
      ExternalBackupService.clearPendingBackup();
    }
  }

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

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(storeSettingsStreamProvider);
    final settings = settingsAsync.asData?.value;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Backup & Restore',
          style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // -----------------------------------------------------------
            // MANUAL BACKUP CARD (§30)
            // -----------------------------------------------------------
            Text(
              'Manual Backup & Export',
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TactileCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                          color: AppColors.primarySoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.shieldCheck,
                          color: AppColors.primary,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Versioned JSON Snapshot',
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Full relational dump including SHA-256 integrity checksum.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (settings?.lastBackupTime != null) ...[
                    Row(
                      children: [
                        const Icon(
                          LucideIcons.clock,
                          size: 14,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Last Backup: ${DateFormat('dd MMM yyyy, hh:mm a').format(settings!.lastBackupTime!)}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isProcessing ? null : _handleManualBackup,
                      icon: const Icon(LucideIcons.download, size: 18),
                      label: _isProcessing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Text('CREATE & SHARE BACKUP NOW'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // -----------------------------------------------------------
            // RESTORE DATABASE CARD (§31)
            // -----------------------------------------------------------
            Text(
              'Database Restore',
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TactileCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.databaseZap,
                          color: AppColors.warning,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Restore From Backup File',
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Verify schema version & checksum, then apply atomically.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Builder(
                    builder: (context) {
                      final licenseState = ref.watch(licenseStateProvider);
                      final canRestore = licenseState.isAccessPermitted;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _isProcessing ? null : _handleRestore,
                              icon: Icon(
                                canRestore
                                    ? LucideIcons.folderUp
                                    : LucideIcons.lock,
                                size: 18,
                              ),
                              label: Text(
                                canRestore
                                    ? 'SELECT JSON FILE & RESTORE'
                                    : 'RESTORE BACKUP [LOCKED]',
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: canRestore
                                    ? AppColors.primary
                                    : AppColors.textSecondary,
                                side: BorderSide(
                                  color: canRestore
                                      ? AppColors.primary
                                      : AppColors.border,
                                  width: 1.5,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                backgroundColor: canRestore
                                    ? Colors.transparent
                                    : Colors.grey.withValues(alpha: 0.08),
                              ),
                            ),
                          ),
                          if (!canRestore) ...[
                            const SizedBox(height: 6),
                            Text(
                              'Available after full activation',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // -----------------------------------------------------------
            // AUTOMATIC BACKUP CONFIGURATION (§32)
            // -----------------------------------------------------------
            Text(
              'Android Background Schedule (§32)',
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TactileCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Automatic Daily Backup',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'Uses Android WorkManager to generate local backup snapshots while respecting battery constraints.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      value: settings?.autoBackupEnabled ?? true,
                      activeThumbColor: AppColors.primary,
                      onChanged: (val) async {
                        final db = ref.read(databaseProvider);
                        await db.updateSettings(
                          StoreSettingsCompanion(autoBackupEnabled: Value(val)),
                        );
                        final s = await db.getSettings();
                        await AutoBackupManager.configureSchedule(
                          enabled: val,
                          intervalHours: s.autoBackupIntervalHours,
                        );
                        HapticFeedback.selectionClick();
                      },
                    ),
                  ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Backup Cadence:',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        AutoBackupManager.formatInterval(
                          settings?.autoBackupIntervalHours ?? -5,
                        ),
                        style: GoogleFonts.outfit(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Storage Location:',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        'App Documents Dir',
                        style: GoogleFonts.outfit(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        settings?.lastBackupTime != null
                            ? 'Last Backup: ${DateFormat('dd MMM yyyy, hh:mm a').format(settings!.lastBackupTime!)}'
                            : 'Last Backup: Never',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const Key('btn_auto_backup_run_now'),
                        onPressed: _isAutoBackupRunning
                            ? null
                            : () async {
                                setState(() => _isAutoBackupRunning = true);
                                try {
                                  final db = ref.read(databaseProvider);
                                  final service = BackupExportService(db);
                                  final file =
                                      await service.performAutomaticBackup();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Backup saved: ${file.path.split('/').last}',
                                      ),
                                      backgroundColor: AppColors.success,
                                    ),
                                  );
                                } catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Backup error: $e'),
                                      backgroundColor: AppColors.error,
                                    ),
                                  );
                                } finally {
                                  if (mounted) {
                                    setState(() => _isAutoBackupRunning = false);
                                  }
                                }
                              },
                        icon: _isAutoBackupRunning
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(LucideIcons.playCircle, size: 14),
                        label: Text(
                          _isAutoBackupRunning ? 'Backing up...' : 'Run Now',
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadii.full),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
