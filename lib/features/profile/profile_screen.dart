import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:drift/drift.dart' show Value;

import '../../core/database/app_database.dart';
import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/ai_invoice_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/entitlement_storage.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/onboarding_tutorial_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/widgets/spotlight_tutorial_overlay.dart';
import 'widgets/check_for_updates_section.dart';
import 'widgets/owner_signature_upload_sheet.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();

  final _storeNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();
  final _drugLicenseCtrl = TextEditingController();

  bool _isLoaded = false;
  bool _isSaving = false;
  bool _isSavingPharmacyInfo = false;
  bool _isSyncingLicense = false;

  bool _passwordProtectionEnabled = false;
  String? _recoveryEmail;
  String? _recoveryPhone;
  Entitlement? _entitlement;
  PlanExpiryCountdown? _countdown;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    final initialSettings = ref.read(storeSettingsStreamProvider).asData?.value;
    if (initialSettings != null) {
      _populate(initialSettings);
    }
    _loadSecurityAndLicenseState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tutStep = ref.read(onboardingTutorialStepProvider);
      if (tutStep == OnboardingTutorialStep.settingsButton ||
          tutStep == OnboardingTutorialStep.pharmacyForm) {
        ref.read(onboardingTutorialStepProvider.notifier).state =
            OnboardingTutorialStep.pharmacyForm;
        Future.delayed(const Duration(milliseconds: 300), () {
          if (!mounted) return;
          final sectionContext =
              OnboardingTutorialKeys.pharmacySectionKey.currentContext;
          if (sectionContext != null && sectionContext.mounted) {
            Scrollable.ensureVisible(
              sectionContext,
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeInOutCubic,
              alignment: 0.12,
            );
          }
        });
      }
    });
  }

  Future<void> _loadSecurityAndLicenseState() async {
    try {
      final db = ref.read(databaseProvider);
      final enabled = await db.isPasswordProtectionEnabled();
      final rec = await db.getRecoveryInfo();
      final ent = await EntitlementStorage.getEntitlement();
      final countdown = await LicenseManager.getSubscriptionCountdown(
        entitlement: ent,
      );
      if (mounted) {
        setState(() {
          _passwordProtectionEnabled = enabled;
          _recoveryEmail = rec.email;
          _recoveryPhone = rec.phone;
          _entitlement = ent;
          _countdown = countdown;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadSecurityState() => _loadSecurityAndLicenseState();

  Future<void> _handleSyncLicense() async {
    setState(() => _isSyncingLicense = true);
    try {
      final res = await LicenseManager.syncEntitlement(force: true);
      final ent = await EntitlementStorage.getEntitlement();
      final countdown = await LicenseManager.getSubscriptionCountdown(
        entitlement: ent,
      );
      final db = ref.read(databaseProvider);
      final lic = await LicenseManager.checkLicense(db);
      ref.read(licenseStateProvider.notifier).state = lic;
      if (mounted) {
        setState(() {
          _entitlement = ent;
          _countdown = countdown;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.success
                  ? (ent != null
                      ? 'License synchronized (${ent.aiApiAccessDisplayLabel}).'
                      : 'License synchronized successfully.')
                  : (res.error ?? 'Sync completed.'),
            ),
            backgroundColor: res.success ? AppColors.success : AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sync failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncingLicense = false);
    }
  }

  void _handleSetPasswordClick() {
    final hasRecovery =
        _recoveryEmail != null &&
        _recoveryEmail!.isNotEmpty &&
        _recoveryPhone != null &&
        _recoveryPhone!.isNotEmpty;
    if (!hasRecovery) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter recovery information first.'),
          backgroundColor: AppColors.error,
        ),
      );
      _openRecoveryInfoDialog(isUpdating: false);
    } else {
      _openCreatePasswordDialog();
    }
  }

  Future<void> _openRecoveryInfoDialog({required bool isUpdating}) async {
    final emailCtrl = TextEditingController(text: _recoveryEmail ?? '');
    final phoneCtrl = TextEditingController(text: _recoveryPhone ?? '');
    String? localError;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.lg),
          ),
          backgroundColor: AppColors.surface,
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
                      isUpdating
                          ? 'Update Recovery Information'
                          : 'Recovery Information',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.x, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Enter recovery details used to verify identity if you forget the store password.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Recovery Email *',
                    prefixIcon: Icon(LucideIcons.mail, size: 18),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Recovery Mobile Number *',
                    prefixIcon: Icon(LucideIcons.phone, size: 18),
                  ),
                ),
                if (localError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    localError!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.error,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final email = emailCtrl.text.trim();
                        final phone = phoneCtrl.text.trim();
                        if (!AuthService.isValidEmail(email)) {
                          setDialogState(
                            () => localError =
                                'Please enter a valid email address.',
                          );
                          return;
                        }
                        if (!AuthService.isValidPhone(phone)) {
                          setDialogState(
                            () => localError =
                                'Please enter a valid 10-digit mobile number.',
                          );
                          return;
                        }

                        final db = ref.read(databaseProvider);
                        await db.saveRecoveryInfo(email, phone);
                        await _loadSecurityState();
                        if (context.mounted) Navigator.pop(ctx);

                        if (!isUpdating && mounted) {
                          _openCreatePasswordDialog();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                      ),
                      child: const Text('SAVE RECOVERY INFO'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openCreatePasswordDialog() async {
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? localError;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.lg),
          ),
          backgroundColor: AppColors.surface,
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
                      'Create Store Password',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.x, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Set a secure password required upon opening the application.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New Password *',
                    prefixIcon: Icon(LucideIcons.lock, size: 18),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm Password *',
                    prefixIcon: Icon(LucideIcons.lockKeyhole, size: 18),
                  ),
                ),
                if (localError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    localError!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.error,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final pass = passCtrl.text.trim();
                        final confirm = confirmCtrl.text.trim();
                        if (pass.isEmpty) {
                          setDialogState(
                            () => localError = 'Password cannot be empty.',
                          );
                          return;
                        }
                        if (pass != confirm) {
                          setDialogState(
                            () => localError = 'Passwords do not match.',
                          );
                          return;
                        }

                        final db = ref.read(databaseProvider);
                        await db.setAppPassword(pass);
                        ref
                                .read(
                                  passwordProtectionEnabledProvider.notifier,
                                )
                                .state =
                            true;
                        ref.read(authUnlockedProvider.notifier).state = true;
                        await _loadSecurityState();
                        if (context.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Password protection enabled successfully!',
                              ),
                              backgroundColor: AppColors.success,
                            ),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                      ),
                      child: const Text('SAVE PASSWORD'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openChangePasswordDialog() async {
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? localError;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.lg),
          ),
          backgroundColor: AppColors.surface,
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
                      'Change Password',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.x, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Enter a new store password to replace the current one.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New Password *',
                    prefixIcon: Icon(LucideIcons.lock, size: 18),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm New Password *',
                    prefixIcon: Icon(LucideIcons.lockKeyhole, size: 18),
                  ),
                ),
                if (localError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    localError!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.error,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final pass = passCtrl.text.trim();
                        final confirm = confirmCtrl.text.trim();
                        if (pass.isEmpty) {
                          setDialogState(
                            () => localError = 'Password cannot be empty.',
                          );
                          return;
                        }
                        if (pass != confirm) {
                          setDialogState(
                            () => localError = 'Passwords do not match.',
                          );
                          return;
                        }

                        final db = ref.read(databaseProvider);
                        await db.setAppPassword(pass);
                        await _loadSecurityState();
                        if (context.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Password updated successfully!'),
                              backgroundColor: AppColors.success,
                            ),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                      ),
                      child: const Text('UPDATE PASSWORD'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeletePassword() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete Password',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: const Text(
          'Are you sure you want to remove password protection? The application will no longer require a password to open.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Delete Password'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final db = ref.read(databaseProvider);
      await db.removeAppPassword();
      ref.read(passwordProtectionEnabledProvider.notifier).state = false;
      await _loadSecurityState();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Password protection removed.'),
            backgroundColor: AppColors.textPrimary,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _storeNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _gstCtrl.dispose();
    _drugLicenseCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _selectAllOnTap(TextEditingController ctrl) {
    if (ctrl.text.isNotEmpty) {
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: ctrl.text.length,
      );
    }
  }

  void _populate(StoreSetting s) {
    if (_isLoaded) return;
    final effectiveStoreName =
        (s.storeName.isEmpty ||
                s.storeName == 'PharmaPro' ||
                s.storeName == 'Pharma Plus')
            ? 'Pharma Pro Plus'
            : s.storeName;
    _storeNameCtrl.text = effectiveStoreName;
    _ownerNameCtrl.text = s.ownerName;
    _phoneCtrl.text = s.phone;
    _emailCtrl.text = s.email;
    _addressCtrl.text = s.address;
    _gstCtrl.text = s.gstNumber;
    _drugLicenseCtrl.text = s.drugLicenseNumber ?? '';
    _isLoaded = true;
    if (mounted) setState(() {});
  }

  Future<void> _handleSavePharmacyInfo() async {
    final storeName = _storeNameCtrl.text.trim();
    final ownerName = _ownerNameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final address = _addressCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final gst = _gstCtrl.text.trim();
    final drugLicense = _drugLicenseCtrl.text.trim();

    if (storeName.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Pharmacy / Store Name is required.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    setState(() => _isSavingPharmacyInfo = true);

    try {
      final db = ref.read(databaseProvider);
      await db.updateSettings(
        StoreSettingsCompanion(
          storeName: Value(storeName),
          ownerName: Value(ownerName),
          phone: Value(phone),
          email: Value(email),
          address: Value(address),
          gstNumber: Value(gst),
          drugLicenseNumber: Value(drugLicense),
        ),
      );
      ref.invalidate(storeSettingsStreamProvider);

      HapticFeedback.heavyImpact();

      if (mounted) {
        final tutStep = ref.read(onboardingTutorialStepProvider);
        if (tutStep == OnboardingTutorialStep.pharmacyForm ||
            tutStep == OnboardingTutorialStep.saveButton) {
          OnboardingTutorialService.advanceToStep(
            ref,
            OnboardingTutorialStep.backButton,
          );
        }

        await showOperationSuccessDialog(
          context: context,
          title: 'Pharmacy Information Saved',
          subtitle: 'Store profile details updated successfully.',
          changes: [
            'Store: $storeName',
            'Owner: $ownerName',
            'Mobile: $phone',
            'Address: $address',
            if (email.isNotEmpty) 'Email: $email',
            if (gst.isNotEmpty) 'GST: $gst',
            if (drugLicense.isNotEmpty) 'Drug License: $drugLicense',
          ],
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error saving pharmacy info: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingPharmacyInfo = false);
    }
  }

  Future<void> _handleOpenSignatureUpload() async {
    final db = ref.read(databaseProvider);
    var loadingDialogShown = false;

    try {
      await AiInvoiceService.resolveCredentials(db);

      final isOnline = await AiInvoiceService.checkInternetConnectivity();
      if (!isOnline) {
        if (mounted) {
          await _showSignatureOfflineDialog();
        }
        return;
      }

      if (!mounted) return;
      loadingDialogShown = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Checking AI Allowance...',
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Verifying shared monthly AI quota',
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
          ),
        ),
      );

      final quota = await AiInvoiceService.fetchMonthlyQuota(db);

      if (loadingDialogShown && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogShown = false;
      }
      if (!mounted) return;

      final response = await OwnerSignatureUploadSheet.show(
        context: context,
        db: db,
        initialQuota: quota,
      );
      if (response == null || !mounted) return;

      await db.saveOwnerSignatureBytes(response.pngBytes);
      ref.invalidate(ownerSignatureStreamProvider);

      if (!mounted) return;
      final sizeKb = (response.pngBytes.length / 1024).toStringAsFixed(1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Owner signature saved ($sizeKb KB). ${response.quota.remaining}/${response.quota.limit} shared AI credits remaining this month.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } on AiInvoiceException catch (e) {
      if (loadingDialogShown && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogShown = false;
      }
      if (!mounted) return;
      if (e.isOffline) {
        await _showSignatureOfflineDialog();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.error,
        ),
      );
    } catch (e) {
      if (loadingDialogShown && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to open signature upload: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _showSignatureOfflineDialog() async {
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
                'Turn On Internet for AI',
                style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          'Uploading a Pharmacy Owner Signature sends the photo to Gemini AI to cleanly remove the background into a tiny PNG for sales slips.\n\nPlease turn on Wi-Fi or mobile data. This action uses 1 credit from your shared monthly AI quota.',
          style: GoogleFonts.inter(fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: () => AiInvoiceService.openInternetSettings(),
            icon: const Icon(LucideIcons.settings, size: 16),
            label: const Text('Network Settings'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _handleOpenSignatureUpload();
            },
            icon: const Icon(LucideIcons.refreshCw, size: 16),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleRemoveSignature() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Text(
          'Remove Owner Signature?',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Future sales receipt PDFs will show the blank Pharmacy Owner Signature line without a digital signature image.',
          style: GoogleFonts.inter(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final db = ref.read(databaseProvider);
    await db.saveOwnerSignatureBytes(null);
    ref.invalidate(ownerSignatureStreamProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pharmacy owner signature removed.'),
          backgroundColor: AppColors.textPrimary,
        ),
      );
    }
  }

  Widget _buildOwnerSignatureSection(Uint8List? sigBytes) {
    final hasSig = sigBytes != null && sigBytes.isNotEmpty;
    return Container(
      key: const Key('pharmacy_owner_signature_card'),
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
          Row(
            children: [
              const Icon(
                LucideIcons.fileBadge,
                size: 17,
                color: AppColors.primaryDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Pharmacy Owner Signature',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: hasSig
                      ? AppColors.success.withValues(alpha: 0.14)
                      : AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
                child: Text(
                  hasSig
                      ? '${(sigBytes.length / 1024).toStringAsFixed(1)} KB PNG'
                      : 'Optional',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: hasSig ? AppColors.success : AppColors.primaryDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Appears directly above "Pharmacy Owner Signature" on printed/shared sales slips. Turn on Internet — AI removes the background using 1 credit from your shared monthly AI quota (same pool as Supplier Management AI).',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          if (hasSig) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  Image.memory(
                    sigBytes,
                    height: 54,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 4),
                  Container(width: 140, height: 1, color: AppColors.textMuted),
                  const SizedBox(height: 3),
                  Text(
                    'Pharmacy Owner Signature',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('btn_upload_signature_photo'),
                    onPressed: _handleOpenSignatureUpload,
                    icon: const Icon(LucideIcons.uploadCloud, size: 16),
                    label: const Text(
                      'Change Signature Photo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  key: const Key('btn_remove_signature_photo'),
                  onPressed: _handleRemoveSignature,
                  icon: const Icon(LucideIcons.trash2, size: 16),
                  label: const Text('Remove'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.error,
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('btn_upload_signature_photo'),
                onPressed: _handleOpenSignatureUpload,
                icon: const Icon(LucideIcons.uploadCloud, size: 17),
                label: const Text('Upload Signature Photo'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final db = ref.read(databaseProvider);
      await db.updateSettings(
        StoreSettingsCompanion(
          storeName: Value(_storeNameCtrl.text.trim()),
          ownerName: Value(_ownerNameCtrl.text.trim()),
          phone: Value(_phoneCtrl.text.trim()),
          email: Value(_emailCtrl.text.trim()),
          address: Value(_addressCtrl.text.trim()),
          gstNumber: Value(_gstCtrl.text.trim()),
          drugLicenseNumber: Value(_drugLicenseCtrl.text.trim()),
        ),
      );

      HapticFeedback.heavyImpact();

      if (mounted) {
        await showSuccessPopup(
          context: context,
          title: 'Store Profile Saved',
          subtitle: 'Store profile and settings updated successfully.',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _showTimeframeSelectionModal(BuildContext context) async {
    final current = ref.read(businessOverviewTimeframeProvider);
    var selectedFilter = current.filter;
    var customStart =
        current.customStartDate ??
        DateTime.now().subtract(const Duration(days: 6));
    var customEnd = current.customEndDate ?? DateTime.now();
    String? dateError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final isCustom =
              selectedFilter == BusinessOverviewTimeframeFilter.custom;

          return Container(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.of(context).viewInsets.bottom +
                  MediaQuery.paddingOf(context).bottom +
                  20,
            ),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(24),
                topRight: Radius.circular(24),
              ),
            ),
            child: SingleChildScrollView(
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
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'SELECT TIMEFRAME',
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                          letterSpacing: 0.5,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          LucideIcons.x,
                          size: 20,
                          color: AppColors.textSecondary,
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ...[
                    (
                      BusinessOverviewTimeframeFilter.oneDay,
                      '1 Day',
                      'Overview for today',
                    ),
                    (
                      BusinessOverviewTimeframeFilter.threeDays,
                      '3 Days',
                      'Overview for last 3 days',
                    ),
                    (
                      BusinessOverviewTimeframeFilter.sevenDays,
                      '7 Days',
                      'Overview for last 7 days',
                    ),
                    (
                      BusinessOverviewTimeframeFilter.oneMonth,
                      '1 Month',
                      'Overview for last 30 days',
                    ),
                    (
                      BusinessOverviewTimeframeFilter.oneYear,
                      '1 Year',
                      'Overview for last 365 days',
                    ),
                    (
                      BusinessOverviewTimeframeFilter.custom,
                      'Custom',
                      'Overview between custom start and end dates',
                    ),
                  ].map((item) {
                    final isSelected = selectedFilter == item.$1;
                    return InkWell(
                      onTap: () {
                        setSheetState(() {
                          selectedFilter = item.$1;
                          if (selectedFilter !=
                              BusinessOverviewTimeframeFilter.custom) {
                            dateError = null;
                          }
                        });
                      },
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppColors.primarySoft
                              : AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(
                            color: isSelected
                                ? AppColors.primary
                                : AppColors.border,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isSelected
                                  ? LucideIcons.checkCircle2
                                  : LucideIcons.circle,
                              size: 20,
                              color: isSelected
                                  ? AppColors.primary
                                  : AppColors.textMuted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.$2,
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? AppColors.primaryDark
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    item.$3,
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  if (isCustom) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Select Date Range',
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () async {
                                    final picked =
                                        await IndianDateFormatter.pickDate(
                                          context: context,
                                          initialDate: customStart,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2035),
                                        );
                                    if (picked != null) {
                                      setSheetState(() {
                                        customStart = picked;
                                        if (customEnd.isBefore(customStart)) {
                                          dateError = 'End date cannot be earlier than start date';
                                        } else {
                                          dateError = null;
                                        }
                                      });
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.sm,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.surface,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.sm,
                                      ),
                                      border: Border.all(
                                        color: AppColors.border,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Start Date (DD/MM/YYYY)',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          IndianDateFormatter.format(
                                            customStart,
                                          ),
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: InkWell(
                                  onTap: () async {
                                    final picked =
                                        await IndianDateFormatter.pickDate(
                                          context: context,
                                          initialDate:
                                              customEnd.isBefore(customStart)
                                              ? customStart
                                              : customEnd,
                                          firstDate: DateTime(2020),
                                          lastDate: DateTime(2035),
                                        );
                                    if (picked != null) {
                                      setSheetState(() {
                                        customEnd = picked;
                                        if (customEnd.isBefore(customStart)) {
                                          dateError = 'End date cannot be earlier than start date';
                                        } else {
                                          dateError = null;
                                        }
                                      });
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.sm,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.surface,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.sm,
                                      ),
                                      border: Border.all(
                                        color: AppColors.border,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'End Date (DD/MM/YYYY)',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          IndianDateFormatter.format(customEnd),
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (dateError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              dateError!,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: dateError != null
                          ? null
                          : () {
                              if (isCustom && customEnd.isBefore(customStart)) {
                                setSheetState(() {
                                  dateError = 'End date cannot be earlier than start date';
                                });
                                return;
                              }
                              HapticFeedback.mediumImpact();
                              ref
                                  .read(
                                    businessOverviewTimeframeProvider.notifier,
                                  )
                                  .state = BusinessOverviewTimeframeState(
                                filter: selectedFilter,
                                customStartDate: isCustom ? customStart : null,
                                customEndDate: isCustom ? customEnd : null,
                              );
                              Navigator.pop(ctx);
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        'Apply Timeframe',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openMetricChartModal(
    BuildContext context, {
    required String metricKey,
    required String metricTitle,
    required bool isCurrency,
  }) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 300),
        reverseDuration: Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
      builder: (ctx) => _InteractiveMetricBarChartModal(
        metricKey: metricKey,
        metricTitle: metricTitle,
        isCurrency: isCurrency,
        db: ref.read(databaseProvider),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<StoreSetting>>(storeSettingsStreamProvider, (
      prev,
      next,
    ) {
      next.whenData((s) {
        if (!_isLoaded && mounted) {
          _populate(s);
        }
      });
    });

    final settingsAsync = ref.watch(storeSettingsStreamProvider);
    final ownerSignatureAsync = ref.watch(ownerSignatureStreamProvider);
    final statsAsync = ref.watch(businessOverviewStatsProvider);
    final timeframeState = ref.watch(businessOverviewTimeframeProvider);
    final tutStep = ref.watch(onboardingTutorialStepProvider);

    final scaffold = Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(gradient: AppColors.heroGradient),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          key: OnboardingTutorialKeys.settingsBackButtonKey,
          icon: const Icon(LucideIcons.arrowLeft, color: Colors.white),
          tooltip: 'Back to Dashboard',
          onPressed: () {
            if (ref.read(onboardingTutorialStepProvider) !=
                OnboardingTutorialStep.none) {
              OnboardingTutorialService.completeTutorial(
                ref,
                db: ref.read(databaseProvider),
              );
            }
            if (context.canPop()) {
              context.pop();
            } else {
              navigateToPrimarySection(ref, context, 0);
            }
          },
        ),
        title: Text(
          'Store Profiles and Settings',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      body: settingsAsync.when(
        data: (settings) {
          if (!_isLoaded) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_isLoaded) _populate(settings);
            });
          }

          return Form(
            key: _formKey,
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.all(20),
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Business Overview Telemetry Card (§20)
                  TactileCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      LucideIcons.barChart3,
                                      size: 20,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            'Business Overview',
                                            style: GoogleFonts.outfit(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'Period: ${timeframeState.label}',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.primary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Material(
                              color: Colors.transparent,
                              child: Tooltip(
                                message: 'Select Time Frame',
                                child: InkWell(
                                  onTap: () =>
                                      _showTimeframeSelectionModal(context),
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.full,
                                  ),
                                  child: Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: AppColors.primarySoft,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: AppColors.primary.withValues(
                                          alpha: 0.35,
                                        ),
                                        width: 1.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppColors.primary.withValues(
                                            alpha: 0.08,
                                          ),
                                          blurRadius: 4,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Center(
                                      child: Icon(
                                        LucideIcons.calendar,
                                        size: 18,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        statsAsync.when(
                          data: (stats) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Purchased Medicine',
                                      value:
                                          '${stats.medicinesPurchased.toInt()} units',
                                      icon: LucideIcons.packagePlus,
                                      color: AppColors.accent,
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'medicines_purchased',
                                        metricTitle: 'Purchased Medicine',
                                        isCurrency: false,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Sold Medicine',
                                      value:
                                          '${stats.medicinesSold.toInt()} units',
                                      icon: LucideIcons.shoppingBag,
                                      color: AppColors.primary,
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'medicines_sold',
                                        metricTitle: 'Sold Medicine',
                                        isCurrency: false,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Purchase Cost',
                                      value: CurrencyUtils.format(
                                        stats.totalPurchaseAmount,
                                      ),
                                      icon: LucideIcons.receipt,
                                      color: AppColors.warning,
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'purchase_cost',
                                        metricTitle: 'Purchase Cost',
                                        isCurrency: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Sales Revenue',
                                      value: CurrencyUtils.format(
                                        stats.totalSalesAmount,
                                      ),
                                      icon: LucideIcons.trendingUp,
                                      color: AppColors.success,
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'sales_revenue',
                                        metricTitle: 'Sales Revenue',
                                        isCurrency: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Cost of Medicines Sold',
                                      value: CurrencyUtils.format(
                                        stats.costOfGoodsSold,
                                      ),
                                      icon: LucideIcons.calculator,
                                      color: const Color(0xFFF97316),
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'cost_of_medicines_sold',
                                        metricTitle: 'Cost of Medicines Sold',
                                        isCurrency: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _StatTile(
                                      label: 'Total Profit',
                                      value: CurrencyUtils.format(
                                        stats.netProfit,
                                      ),
                                      icon: LucideIcons.wallet,
                                      color: const Color(0xFF0D9488),
                                      onTap: () => _openMetricChartModal(
                                        context,
                                        metricKey: 'total_profit',
                                        metricTitle: 'Total Profit',
                                        isCurrency: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: Text(
                                  '* Total Profit represents gross profit before general operating expenses.',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontStyle: FontStyle.italic,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          loading: () => const Center(
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                          error: (err, _) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Text(
                              'Error loading stats: $err',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.error,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Check for Updates Card (Phase 2 Zeronnn Technologies Integration)
                  const CheckForUpdatesSection(),
                  const SizedBox(height: 20),

                  // Subscription & Entitlement Details Card (§13)
                  TactileCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF005AD7),
                                      shape: BoxShape.circle,
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    padding: EdgeInsets.zero,
                                    child: Image.asset(
                                      'assets/images/app_logo_circle.png',
                                      fit: BoxFit.cover,
                                      alignment: Alignment.center,
                                      errorBuilder:
                                          (context, error, stackTrace) =>
                                              Image.asset(
                                                'assets/images/app_logo_circle.png',
                                                fit: BoxFit.cover,
                                                alignment: Alignment.center,
                                              ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'License & Plan',
                                          style: GoogleFonts.outfit(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          'ZERONNN TECHNOLOGIES',
                                          style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.primaryLight,
                                            letterSpacing: 0.5,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: _isSyncingLicense
                                  ? null
                                  : _handleSyncLicense,
                              icon: _isSyncingLicense
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      LucideIcons.refreshCw,
                                      size: 12,
                                      color: Colors.white,
                                    ),
                              label: Text(
                                _isSyncingLicense
                                    ? 'SYNCING...'
                                    : 'SYNC LICENSE',
                                style: GoogleFonts.outfit(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.full,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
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
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Current Plan',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            _entitlement != null
                                                ? _entitlement!.displayPlanName
                                                : 'Full License',
                                            style: GoogleFonts.outfit(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          (_entitlement?.status == 'ACTIVE' ||
                                              _entitlement?.status ==
                                                  'TRIAL_ACTIVE' ||
                                              _entitlement?.isPaid == true)
                                          ? AppColors.successBg
                                          : AppColors.errorBg,
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.full,
                                      ),
                                      border: Border.all(
                                        color:
                                            (_entitlement?.status == 'ACTIVE' ||
                                                _entitlement?.status ==
                                                    'TRIAL_ACTIVE' ||
                                                _entitlement?.isPaid == true)
                                            ? AppColors.success.withValues(
                                                alpha: 0.3,
                                              )
                                            : AppColors.error.withValues(
                                                alpha: 0.3,
                                              ),
                                      ),
                                    ),
                                    child: Text(
                                      (_entitlement?.status == 'ACTIVE' ||
                                              _entitlement?.status ==
                                                  'TRIAL_ACTIVE' ||
                                              _entitlement?.isPaid == true)
                                          ? 'ACTIVE'
                                          : (_entitlement?.status ?? 'ACTIVE'),
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color:
                                            (_entitlement?.status == 'ACTIVE' ||
                                                _entitlement?.status ==
                                                    'TRIAL_ACTIVE' ||
                                                _entitlement?.isPaid == true)
                                            ? AppColors.success
                                            : AppColors.error,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(
                                height: 20,
                                color: AppColors.border,
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Subscription Started',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          LicenseManager.formatKolkataDate(
                                            _entitlement
                                                    ?.subscriptionStartedAt ??
                                                _entitlement?.trialStartedAt ??
                                                _entitlement?.issuedAt,
                                          ),
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Access Valid Until',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _entitlement?.isPermanentlyPaid ==
                                                  true
                                              ? 'Permanent Access'
                                              : (_entitlement
                                                            ?.subscriptionExpiresAt !=
                                                        null
                                                    ? LicenseManager.formatKolkataDate(
                                                        _entitlement!
                                                            .subscriptionExpiresAt,
                                                      )
                                                    : (_entitlement
                                                                  ?.trialExpiresAt !=
                                                              null
                                                          ? LicenseManager.formatKolkataDateTime(
                                                              _entitlement!
                                                                  .trialExpiresAt,
                                                            )
                                                          : 'Permanent Access')),
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                _entitlement
                                                        ?.isPermanentlyPaid ==
                                                    true
                                                ? AppColors.primaryDark
                                                : AppColors.textPrimary,
                                          ),
                                        ),
                                        if (_countdown != null &&
                                            _entitlement?.isPermanentlyPaid !=
                                                true) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            _countdown!.message,
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: _countdown!.isExpired
                                                  ? AppColors.error
                                                  : (_countdown!.daysRemaining <=
                                                            3
                                                        ? const Color(
                                                            0xFFD97706,
                                                          )
                                                        : AppColors
                                                              .primaryDark),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (_entitlement?.customerName != null &&
                                  _entitlement!.customerName!
                                      .trim()
                                      .isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  'Licensed to: ${_entitlement!.customerName}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: (_entitlement?.isUnlimitedAiApi == true)
                                      ? AppColors.success.withValues(alpha: 0.1)
                                      : AppColors.primary.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.sm,
                                  ),
                                  border: Border.all(
                                    color: (_entitlement?.isUnlimitedAiApi == true)
                                        ? AppColors.success.withValues(alpha: 0.28)
                                        : AppColors.primary.withValues(alpha: 0.22),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      LucideIcons.sparkles,
                                      size: 14,
                                      color: (_entitlement?.isUnlimitedAiApi == true)
                                          ? AppColors.success
                                          : AppColors.primaryDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'AI Invoice Access: ${_entitlement?.aiApiAccessDisplayLabel ?? 'Limited (4 / month)'}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: (_entitlement?.isUnlimitedAiApi == true)
                                              ? AppColors.success
                                              : AppColors.primaryDark,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Store Profile Card
                  TactileCard(
                    key: OnboardingTutorialKeys.pharmacySectionKey,
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: const BoxDecoration(
                                color: Color(0xFF005AD7),
                                shape: BoxShape.circle,
                              ),
                              clipBehavior: Clip.antiAlias,
                              padding: EdgeInsets.zero,
                              child: Image.asset(
                                'assets/images/app_logo_circle.png',
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                errorBuilder: (context, error, stackTrace) =>
                                    Image.asset(
                                      'assets/images/app_logo_circle.png',
                                      fit: BoxFit.cover,
                                      alignment: Alignment.center,
                                    ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              'Pharmacy Information',
                              style: GoogleFonts.outfit(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _storeNameCtrl,
                          textCapitalization: TextCapitalization.words,
                          onTap: () => _selectAllOnTap(_storeNameCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Pharmacy / Store Name *',
                            prefixIcon: Icon(LucideIcons.store, size: 18),
                          ),
                          validator: (v) =>
                              (v == null || v.isEmpty) ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _ownerNameCtrl,
                          textCapitalization: TextCapitalization.words,
                          onTap: () => _selectAllOnTap(_ownerNameCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Owner / Chief Pharmacist',
                            prefixIcon: Icon(LucideIcons.user, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          onTap: () => _selectAllOnTap(_emailCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Email Address',
                            prefixIcon: Icon(LucideIcons.mail, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          onTap: () => _selectAllOnTap(_phoneCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Mobile Number *',
                            prefixIcon: Icon(LucideIcons.phone, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _addressCtrl,
                          onTap: () => _selectAllOnTap(_addressCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Physical Address',
                            prefixIcon: Icon(LucideIcons.mapPin, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _gstCtrl,
                          textCapitalization: TextCapitalization.characters,
                          onTap: () => _selectAllOnTap(_gstCtrl),
                          decoration: const InputDecoration(
                            labelText: 'GSTIN (Optional)',
                            prefixIcon: Icon(LucideIcons.fileBadge, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('input_store_drug_license'),
                          controller: _drugLicenseCtrl,
                          textCapitalization: TextCapitalization.characters,
                          onTap: () => _selectAllOnTap(_drugLicenseCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Drug License Number (Optional)',
                            prefixIcon: Icon(LucideIcons.shieldCheck, size: 18),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _buildOwnerSignatureSection(
                          ownerSignatureAsync.asData?.value,
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            key: OnboardingTutorialKeys.saveButtonKey,
                            onPressed: _isSavingPharmacyInfo
                                ? null
                                : _handleSavePharmacyInfo,
                            icon: _isSavingPharmacyInfo
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(LucideIcons.save, size: 16),
                            label: Text(
                              'SAVE',
                              style: GoogleFonts.outfit(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.md,
                                ),
                              ),
                              elevation: 0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Open Sell Medicine Directly Setting Card (Phase 2)
                  TactileCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppColors.primary.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  LucideIcons.shoppingBag,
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
                                      'Open Sell Medicine Directly',
                                      style: GoogleFonts.outfit(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Open Sell Medicine directly on app startup with search field focused.',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: ref.watch(openSellMedicineDirectlyProvider),
                          activeTrackColor: AppColors.primary,
                          onChanged: (val) {
                            ref
                                .read(openSellMedicineDirectlyProvider.notifier)
                                .setEnabled(val);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Store Security & Password Card (§9-§16)
                  TactileCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.shieldCheck,
                              size: 20,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'SET PASSWORD',
                              style: GoogleFonts.outfit(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            if (_passwordProtectionEnabled)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.successBg,
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.full,
                                  ),
                                  border: Border.all(
                                    color: AppColors.success.withValues(
                                      alpha: 0.3,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      LucideIcons.lock,
                                      size: 12,
                                      color: AppColors.success,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Active',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.success,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Protect application access with persistent database-backed password security.',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Recovery Information Profile Display (§11)
                        if (_recoveryEmail != null &&
                            _recoveryEmail!.isNotEmpty) ...[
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
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Recovery Profile',
                                      style: GoogleFonts.outfit(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () => _openRecoveryInfoDialog(
                                        isUpdating: true,
                                      ),
                                      child: Text(
                                        'Edit Details',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    const Icon(
                                      LucideIcons.mail,
                                      size: 14,
                                      color: AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Recovery Email: ${AuthService.maskEmail(_recoveryEmail)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(
                                      LucideIcons.phone,
                                      size: 14,
                                      color: AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Recovery Mobile: ${AuthService.maskPhone(_recoveryPhone)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        // Action Buttons (§10, §14, §15)
                        if (!_passwordProtectionEnabled) ...[
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _handleSetPasswordClick,
                              icon: const Icon(LucideIcons.keyRound, size: 16),
                              label: const Text('SET PASSWORD'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: const BorderSide(
                                  color: AppColors.primary,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.md,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _openChangePasswordDialog,
                                  icon: const Icon(
                                    LucideIcons.keyRound,
                                    size: 15,
                                  ),
                                  label: const Text('Change Password'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primary,
                                    side: const BorderSide(
                                      color: AppColors.primary,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _confirmDeletePassword,
                                  icon: const Icon(
                                    LucideIcons.trash2,
                                    size: 15,
                                    color: AppColors.error,
                                  ),
                                  label: const Text(
                                    'Delete Password',
                                    style: TextStyle(color: AppColors.error),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: BorderSide(
                                      color: AppColors.error.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Save Button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _isSaving ? null : _handleSave,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: AppColors.primary,
                      ),
                      child: _isSaving
                          ? const CircularProgressIndicator(color: Colors.white)
                          : Text(
                              'SAVE STORE PROFILE',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                  SizedBox(
                    height: MediaQuery.viewPaddingOf(context).bottom + 20,
                  ),
                ],
              ),
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error: $err')),
      ),
    );

    Widget? overlay;
    if (tutStep == OnboardingTutorialStep.pharmacyForm) {
      overlay = SpotlightTutorialOverlay(
        targetKey: OnboardingTutorialKeys.pharmacySectionKey,
        stepBadge: 'Step 2 of 4',
        title: 'Enter Pharmacy Details',
        instruction:
            'Enter your pharmacy information here. These details can be updated later from Settings.',
        nextActionLabel: 'Proceed to Save',
        onNextAction: () => OnboardingTutorialService.advanceToStep(
          ref,
          OnboardingTutorialStep.saveButton,
        ),
        onSkip: () => OnboardingTutorialService.skipTutorial(
          ref,
          db: ref.read(databaseProvider),
        ),
      );
    } else if (tutStep == OnboardingTutorialStep.saveButton) {
      overlay = SpotlightTutorialOverlay(
        targetKey: OnboardingTutorialKeys.saveButtonKey,
        stepBadge: 'Step 3 of 4',
        title: 'Save Information',
        instruction: 'Save your pharmacy information to continue.',
        onSkip: () => OnboardingTutorialService.skipTutorial(
          ref,
          db: ref.read(databaseProvider),
        ),
      );
    } else if (tutStep == OnboardingTutorialStep.backButton) {
      overlay = SpotlightTutorialOverlay(
        targetKey: OnboardingTutorialKeys.settingsBackButtonKey,
        stepBadge: 'Step 4 of 4',
        title: 'Return to Dashboard',
        instruction:
            'Your pharmacy information has been saved. Now return to the previous screen using the Back button.',
        nextActionLabel: 'Back to Dashboard',
        onNextAction: () {
          OnboardingTutorialService.completeTutorial(
            ref,
            db: ref.read(databaseProvider),
          );
          Navigator.pop(context);
        },
        onSkip: () => OnboardingTutorialService.skipTutorial(
          ref,
          db: ref.read(databaseProvider),
        ),
      );
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (ref.read(onboardingTutorialStepProvider) !=
            OnboardingTutorialStep.none) {
          OnboardingTutorialService.completeTutorial(
            ref,
            db: ref.read(databaseProvider),
          );
        }
      },
      child: overlay != null ? Stack(children: [scaffold, overlay]) : scaffold,
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onTap != null)
                    Icon(
                      LucideIcons.barChart2,
                      size: 12,
                      color: AppColors.textMuted.withValues(alpha: 0.6),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InteractiveMetricBarChartModal extends StatefulWidget {
  final String metricKey;
  final String metricTitle;
  final bool isCurrency;
  final AppDatabase db;

  const _InteractiveMetricBarChartModal({
    required this.metricKey,
    required this.metricTitle,
    required this.isCurrency,
    required this.db,
  });

  @override
  State<_InteractiveMetricBarChartModal> createState() =>
      _InteractiveMetricBarChartModalState();
}

class _InteractiveMetricBarChartModalState
    extends State<_InteractiveMetricBarChartModal> {
  String _selectedInterval = 'daily'; // 'daily', 'weekly', 'monthly'
  bool _isLoading = true;
  List<BusinessOverviewChartPoint> _points = [];
  int? _selectedPointIndex;
  final Map<String, List<BusinessOverviewChartPoint>> _cachedData = {};

  @override
  void initState() {
    super.initState();
    _preloadAllIntervals();
  }

  Future<void> _preloadAllIntervals() async {
    setState(() => _isLoading = true);
    try {
      // 1. Fetch the active interval immediately for initial display
      final initialData = await widget.db.getBusinessOverviewChartData(
        metricKey: widget.metricKey,
        interval: _selectedInterval,
      );
      _cachedData[_selectedInterval] = initialData;
      if (mounted) {
        setState(() {
          _points = initialData;
          _isLoading = false;
          _selectedPointIndex = initialData.isNotEmpty ? initialData.length - 1 : null;
        });
      }

      // 2. Pre-fetch remaining intervals in background to make switching instant
      final remaining = ['daily', 'weekly', 'monthly'].where((i) => i != _selectedInterval);
      for (final interval in remaining) {
        final data = await widget.db.getBusinessOverviewChartData(
          metricKey: widget.metricKey,
          interval: interval,
        );
        _cachedData[interval] = data;
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _changeInterval(String interval) {
    if (_selectedInterval == interval) return;
    HapticFeedback.selectionClick();

    // Instant zero-lag cache swap if already prefetched
    if (_cachedData.containsKey(interval)) {
      final cached = _cachedData[interval]!;
      setState(() {
        _selectedInterval = interval;
        _points = cached;
        _isLoading = false;
        _selectedPointIndex = cached.isNotEmpty ? cached.length - 1 : null;
      });
      return;
    }

    // Graceful fallback if background fetch is still in progress
    setState(() {
      _selectedInterval = interval;
      _isLoading = true;
    });
    widget.db.getBusinessOverviewChartData(
      metricKey: widget.metricKey,
      interval: interval,
    ).then((data) {
      if (mounted && _selectedInterval == interval) {
        _cachedData[interval] = data;
        setState(() {
          _points = data;
          _isLoading = false;
          _selectedPointIndex = data.isNotEmpty ? data.length - 1 : null;
        });
      }
    }).catchError((_) {
      if (mounted && _selectedInterval == interval) {
        setState(() => _isLoading = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final double totalValue = _points.fold(0.0, (sum, p) => sum + p.value);
    final double avgValue = _points.isNotEmpty
        ? totalValue / _points.length
        : 0.0;
    final double maxValue = _points.fold(
      0.0,
      (max, p) => math.max(max, p.value),
    );

    final selectedPoint =
        (_selectedPointIndex != null &&
            _selectedPointIndex! >= 0 &&
            _selectedPointIndex! < _points.length)
        ? _points[_selectedPointIndex!]
        : null;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.viewPaddingOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header: Metric Name & Close Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.metricTitle,
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      'Interactive Trend Analysis',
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
                color: AppColors.textSecondary,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Interval Segmented Control (Daily / Weekly / Monthly)
          Container(
            height: 38,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                _buildIntervalTab('Daily', 'daily'),
                _buildIntervalTab('Weekly', 'weekly'),
                _buildIntervalTab('Monthly', 'monthly'),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Summary Stats Pill Row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.15),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildSummaryStat(
                  'Total',
                  widget.isCurrency
                      ? CurrencyUtils.format(totalValue)
                      : '${totalValue.toInt()} units',
                ),
                Container(width: 1, height: 24, color: AppColors.border),
                _buildSummaryStat(
                  'Average',
                  widget.isCurrency
                      ? CurrencyUtils.format(avgValue)
                      : '${avgValue.toStringAsFixed(1)}/period',
                ),
                Container(width: 1, height: 24, color: AppColors.border),
                _buildSummaryStat(
                  'Peak',
                  widget.isCurrency
                      ? CurrencyUtils.format(maxValue)
                      : '${maxValue.toInt()} units',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Active Tooltip / Inspect Box
          if (selectedPoint != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.calendar,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        selectedPoint.fullDateLabel,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    widget.isCurrency
                        ? CurrencyUtils.format(selectedPoint.value)
                        : '${selectedPoint.value.toInt()} units',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ],
              ),
            ),

          // Bar Chart Surface
          if (_isLoading)
            const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_points.isEmpty || maxValue <= 0)
            SizedBox(
              height: 200,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      LucideIcons.barChart2,
                      size: 36,
                      color: AppColors.textMuted.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'No ${widget.metricTitle.toLowerCase()} activity recorded',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 210,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final barCount = _points.length;
                  final availableWidth = constraints.maxWidth;
                  final itemWidth = (availableWidth / barCount).clamp(
                    18.0,
                    48.0,
                  );

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(_points.length, (idx) {
                      final p = _points[idx];
                      final isSelected = _selectedPointIndex == idx;
                      final isPeak = p.value == maxValue && maxValue > 0;
                      final ratio = maxValue > 0
                          ? (p.value / maxValue).clamp(0.04, 1.0)
                          : 0.04;
                      final barHeight = (150 * ratio);

                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedPointIndex = idx);
                        },
                        child: SizedBox(
                          width: itemWidth,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              // Optional value label on top if peak or selected
                              if (isSelected || isPeak)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.isCurrency
                                        ? '₹${p.value >= 1000 ? "${(p.value / 1000).toStringAsFixed(1)}k" : p.value.toInt()}'
                                        : '${p.value.toInt()}',
                                    style: GoogleFonts.inter(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? AppColors.primary
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                )
                              else
                                const SizedBox(height: 12),
                              const SizedBox(height: 4),

                              // Bar Graphic
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeOutCubic,
                                height: barHeight,
                                width: (itemWidth * 0.65).clamp(8.0, 24.0),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppColors.primary
                                      : (isPeak
                                            ? AppColors.accent
                                            : (p.value > 0
                                                  ? AppColors.primary
                                                        .withValues(alpha: 0.35)
                                                  : AppColors.border)),
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4),
                                  ),
                                  boxShadow: isSelected
                                      ? [
                                          BoxShadow(
                                            color: AppColors.primary.withValues(
                                              alpha: 0.3,
                                            ),
                                            blurRadius: 6,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 6),

                              // X-Axis Label
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  p.label,
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    fontWeight: isSelected
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? AppColors.primaryDark
                                        : AppColors.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildIntervalTab(String title, String key) {
    final isActive = _selectedInterval == key;
    return Expanded(
      child: GestureDetector(
        onTap: () => _changeInterval(key),
        child: Container(
          decoration: BoxDecoration(
            color: isActive ? AppColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
              color: isActive ? AppColors.primaryDark : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryStat(String label, String value) {
    return Column(
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: AppColors.primaryDark,
          ),
        ),
      ],
    );
  }
}
