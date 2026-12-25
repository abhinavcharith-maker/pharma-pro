import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/support_config.dart';
import '../../core/database/app_database.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';

class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isVerifying = false;
  bool _isRestoring = false;
  bool _isDownloading = false;
  bool _isSharing = false;
  String? _errorMessage;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleUnlock() async {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      setState(() => _errorMessage = 'Please enter your password.');
      return;
    }

    setState(() {
      _isVerifying = true;
      _errorMessage = null;
    });

    try {
      final db = ref.read(databaseProvider);
      final isValid = await db.verifyAppPassword(password);
      if (isValid) {
        FocusManager.instance.primaryFocus?.unfocus();
        HapticFeedback.lightImpact();
        ref.read(authUnlockedProvider.notifier).state = true;
      } else {
        HapticFeedback.heavyImpact();
        setState(() {
          _isVerifying = false;
          _errorMessage = 'Incorrect password. Please try again.';
        });
      }
    } catch (e) {
      setState(() {
        _isVerifying = false;
        _errorMessage = 'Verification error: $e';
      });
    }
  }

  Future<void> _handleForgotPassword() async {
    final db = ref.read(databaseProvider);
    final hasRec = await db.hasRecoveryInfo();
    if (!hasRec && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No recovery information has been set for this application.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ForgotPasswordRecoveryDialog(db: db),
    );
  }

  Future<void> _handleShareBackup() async {
    setState(() => _isSharing = true);
    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);
    try {
      final path = await service.createAndShareBackup();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup ready: ${path.split('/').last}'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup share failed: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _handleDownloadBackup() async {
    setState(() => _isDownloading = true);
    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);
    try {
      final savedPath = await service.downloadBackupToFile();
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
            title: Row(
              children: [
                const Icon(LucideIcons.checkCircle2, color: AppColors.success, size: 24),
                const SizedBox(width: 8),
                Text(
                  'Backup Downloaded',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 18),
                ),
              ],
            ),
            content: Text(
              'Saved successfully to Downloads folder:\n${savedPath.split('/').last}',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup download failed: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  Future<void> _handleRestoreBackup() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json', 'db'],
    );

    if (files.isEmpty) {
      return;
    }

    final selectedFile = files.first;
    final fileName = selectedFile.name;

    setState(() {
      _isRestoring = true;
      _errorMessage = null;
    });

    Map<String, dynamic> parsedData;
    try {
      final content = await BackupExportService.extractContentFromPlatformFile(
        selectedFile,
      );
      if (content == null || content.trim().isEmpty) {
        throw const FormatException(
          'The selected backup file is empty or could not be read.',
        );
      }

      // Decode and verify checksum in background isolate via pure worker
      parsedData = await BackupExportService.decodeAndVerifyInIsolate(content);
    } catch (e, st) {
      debugPrint('Lock screen backup validation error: $e\n$st');
      if (mounted) {
        setState(() => _isRestoring = false);
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
            title: Row(
              children: [
                const Icon(LucideIcons.alertTriangle, color: AppColors.error, size: 22),
                const SizedBox(width: 8),
                Text('Restore Failed', style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: AppColors.error, fontSize: 18)),
              ],
            ),
            content: Text(
              e is FormatException ? e.message : 'The selected backup file is invalid, incompatible, or corrupted.',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
            ],
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() => _isRestoring = false);

    // Confirmation step before performing the restore
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
        title: Row(
          children: [
            const Icon(LucideIcons.refreshCw, color: AppColors.primaryDark, size: 24),
            const SizedBox(width: 8),
            Text(
              'Confirm Restore',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 18),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Verified backup: "$fileName"',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13),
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
                  Text('• Medicines: ${parsedData['medicines']}', style: GoogleFonts.inter(fontSize: 12)),
                  Text('• Batches: ${parsedData['batches']}', style: GoogleFonts.inter(fontSize: 12)),
                  Text('• Sales Invoices: ${parsedData['sales']}', style: GoogleFonts.inter(fontSize: 12)),
                  Text('• Purchase Orders: ${parsedData['purchases']}', style: GoogleFonts.inter(fontSize: 12)),
                  if (parsedData['exportedAt'] != null)
                    Text('• Backup Date: ${parsedData['exportedAt']}', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
              ),
              child: Text(
                'WARNING: Restoring will overwrite existing tables with data from this file. This action cannot be undone.',
                style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.error),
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

    if (confirmed != true || !mounted) return;

    setState(() => _isRestoring = true);
    final db = ref.read(databaseProvider);

    try {
      await db.restoreBackupPayload(parsedData['payload'] as Map<String, dynamic>);
      HapticFeedback.heavyImpact();

      // Invalidate all relevant stream providers to refresh UI state immediately
      ref.invalidate(medicinesWithStockStreamProvider);
      ref.invalidate(activeMedicinesStreamProvider);
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(allBatchesWithMedicineStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);
      ref.invalidate(recentActivitiesStreamProvider);
      ref.invalidate(businessOverviewStatsProvider);
      ref.invalidate(notificationCountsStreamProvider);
      ref.invalidate(unseenNotificationCountsStreamProvider);
      ref.invalidate(supplierSummariesStreamProvider);
      ref.invalidate(storeSettingsStreamProvider);

      // Check restored security state
      final isPasswordEnabled = await db.isPasswordProtectionEnabled();
      final rec = await db.getRecoveryInfo();
      ref.read(passwordProtectionEnabledProvider.notifier).state = isPasswordEnabled;
      ref.read(recoveryInfoProvider.notifier).state = rec;

      if (mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
            title: Row(
              children: [
                const Icon(LucideIcons.checkCircle2, color: AppColors.success, size: 24),
                const SizedBox(width: 8),
                Text(
                  'Backup Restored',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 18),
                ),
              ],
            ),
            content: Text(
              'Your pharmacy database has been successfully restored. All medicines, batches, inventory, and records are now available.',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
            ),
            actions: [
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  if (!isPasswordEnabled) {
                    ref.read(authUnlockedProvider.notifier).state = true;
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e, st) {
      debugPrint('Lock screen restore error: $e\n$st');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
            title: Row(
              children: [
                const Icon(LucideIcons.alertTriangle, color: AppColors.error, size: 22),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w700, color: AppColors.error, fontSize: 18),
                ),
              ],
            ),
            content: Text(
              'The backup was validated, but the database could not be restored. No existing data was changed.',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRestoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final storeSettings = ref.watch(storeSettingsStreamProvider).asData?.value;
    final storeName = storeSettings?.storeName.isNotEmpty == true ? storeSettings!.storeName : 'PharmaPro Mobile';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: TactileCard(
                padding: const EdgeInsets.all(24),
                borderRadius: AppRadii.xl,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.primaryLight, width: 2),
                      ),
                      child: const Icon(LucideIcons.lock, color: AppColors.primary, size: 30),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      storeName,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.outfit(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Enter store password to continue',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      autofocus: true,
                      onSubmitted: (_) => _handleUnlock(),
                      decoration: InputDecoration(
                        labelText: 'Store Password',
                        prefixIcon: const Icon(LucideIcons.keyRound, size: 18),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                        ),
                      ),
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(LucideIcons.alertCircle, size: 14, color: AppColors.error),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: GoogleFonts.inter(fontSize: 12, color: AppColors.error, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _isVerifying ? null : _handleUnlock,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                        ),
                        child: _isVerifying
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : Text(
                                'UNLOCK APPLICATION',
                                style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.w700),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _handleForgotPassword,
                      child: Text(
                        'Forgot Password?',
                        style: GoogleFonts.inter(fontSize: 13, color: AppColors.primary, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Divider(height: 1, color: AppColors.border),
                    const SizedBox(height: 14),

                    // 1. SHARE DATA BACKUP
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        onPressed: (_isSharing || _isDownloading || _isRestoring) ? null : _handleShareBackup,
                        icon: _isSharing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(LucideIcons.share2, size: 17, color: Colors.white),
                        label: Text(
                          _isSharing ? 'PREPARING SHARE...' : 'SHARE DATA BACKUP',
                          style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: 0.4),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4F46E5), // Indigo
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // 2. DOWNLOAD DATA BACKUP
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        onPressed: (_isSharing || _isDownloading || _isRestoring) ? null : _handleDownloadBackup,
                        icon: _isDownloading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(LucideIcons.hardDriveDownload, size: 17, color: Colors.white),
                        label: Text(
                          _isDownloading ? 'DOWNLOADING...' : 'DOWNLOAD DATA BACKUP',
                          style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: 0.4),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0D9488), // Teal / Emerald
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // 3. SELECT FILE & RESTORE
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        onPressed: (_isSharing || _isDownloading || _isRestoring) ? null : _handleRestoreBackup,
                        icon: _isRestoring
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(LucideIcons.refreshCw, size: 17, color: Colors.white),
                        label: Text(
                          _isRestoring ? 'RESTORING DATA...' : 'SELECT FILE & RESTORE',
                          style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: 0.4),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD97706), // Amber
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextButton.icon(
                      onPressed: () async {
                        try {
                          await launchUrl(
                            SupportConfig.phoneUri,
                            mode: LaunchMode.externalApplication,
                          );
                        } catch (_) {}
                      },
                      icon: const Icon(LucideIcons.headphones, size: 14, color: AppColors.textSecondary),
                      label: Text(
                        'Customer Care: ${SupportConfig.formattedSupportPhone}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ForgotPasswordRecoveryDialog extends ConsumerStatefulWidget {
  final AppDatabase db;
  const _ForgotPasswordRecoveryDialog({required this.db});

  @override
  ConsumerState<_ForgotPasswordRecoveryDialog> createState() => _ForgotPasswordRecoveryDialogState();
}

class _ForgotPasswordRecoveryDialogState extends ConsumerState<_ForgotPasswordRecoveryDialog> {
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _newPassCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();

  bool _isVerified = false;
  bool _isProcessing = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _verifyRecovery() async {
    final email = _emailCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();

    if (email.isEmpty || phone.isEmpty) {
      setState(() => _error = 'Please enter both recovery email and mobile number.');
      return;
    }

    setState(() {
      _isProcessing = true;
      _error = null;
    });

    final verified = await widget.db.verifyRecoveryInfo(email, phone);
    if (!mounted) return;

    if (verified) {
      HapticFeedback.lightImpact();
      setState(() {
        _isVerified = true;
        _isProcessing = false;
        _error = null;
      });
    } else {
      HapticFeedback.heavyImpact();
      setState(() {
        _isProcessing = false;
        _error = 'Recovery details do not match our records. Please verify and try again.';
      });
    }
  }

  Future<void> _saveNewPassword() async {
    final newPass = _newPassCtrl.text.trim();
    final confirmPass = _confirmPassCtrl.text.trim();

    if (newPass.isEmpty) {
      setState(() => _error = 'Password cannot be empty.');
      return;
    }
    if (newPass != confirmPass) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }

    setState(() {
      _isProcessing = true;
      _error = null;
    });

    await widget.db.setAppPassword(newPass);
    ref.read(authUnlockedProvider.notifier).state = true;
    ref.read(passwordProtectionEnabledProvider.notifier).state = true;

    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password reset successfully! Application unlocked.'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.lg)),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _isVerified ? 'Create New Password' : 'Password Recovery',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 18),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _isVerified
                    ? 'Recovery verified. Enter a new password for your pharmacy application.'
                    : 'Provide the saved recovery email and recovery mobile number to verify your identity.',
                style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              if (!_isVerified) ...[
                TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Recovery Email *',
                    prefixIcon: Icon(LucideIcons.mail, size: 18),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Recovery Mobile Number *',
                    prefixIcon: Icon(LucideIcons.phone, size: 18),
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _newPassCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New Password *',
                    prefixIcon: Icon(LucideIcons.lock, size: 18),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmPassCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm New Password *',
                    prefixIcon: Icon(LucideIcons.lockKeyhole, size: 18),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(LucideIcons.alertCircle, size: 14, color: AppColors.error),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _error!,
                        style: GoogleFonts.inter(fontSize: 12, color: AppColors.error),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: _isProcessing ? null : (_isVerified ? _saveNewPassword : _verifyRecovery),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.sm)),
                    ),
                    child: _isProcessing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Text(_isVerified ? 'SAVE & UNLOCK' : 'VERIFY DETAILS'),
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
