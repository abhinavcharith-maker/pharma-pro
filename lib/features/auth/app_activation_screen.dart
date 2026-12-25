import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/support_config.dart';
import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/activation_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/entitlement_storage.dart';
import '../../core/services/license_manager.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/services/onboarding_tutorial_service.dart';

/// Screen visual state
enum ActivationStep {
  credentials, // STATE 1: Enter email & mobile, Request Activation
  codeEntry, // STATE 2: Request ID displayed, enter code XXXX-XXXX
  welcomeTrial, // STATE 3: FREE TRIAL Welcome Page
  welcomePaid, // STATE 4: PAID Welcome Page
}

class AppActivationScreen extends ConsumerStatefulWidget {
  final bool enablePolling;
  final ActivationStep? initialStep;
  final String? initialTrialDuration;
  final String? initialCustomerName;
  final LicenseState? initialLicenseState;

  const AppActivationScreen({
    super.key,
    this.enablePolling = true,
    this.initialStep,
    this.initialTrialDuration,
    this.initialCustomerName,
    this.initialLicenseState,
  });

  @override
  ConsumerState<AppActivationScreen> createState() =>
      _AppActivationScreenState();
}

class _AppActivationScreenState extends ConsumerState<AppActivationScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _mobileController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();

  ActivationStep _currentStep = ActivationStep.credentials;

  bool _isCheckingInternet = false;
  bool _isLoading = false;
  bool _isOnline = false;
  bool _obscureCode = true;
  bool _isExistingRequest = false;
  bool _showManualCredentials = false;

  String? _installationId;
  String? _requestId;
  String? _customerId;
  String? _customerName;
  String? _accountType;
  String? _trialDuration;
  LicenseState _currentLicenseState = LicenseState.notActivated;
  String? _errorMessage;
  String? _statusMessage;
  int? _remainingAttempts;

  Timer? _connectivityPollTimer;

  @override
  void initState() {
    super.initState();
    if (widget.initialStep != null) {
      _currentStep = widget.initialStep!;
    }
    if (widget.initialTrialDuration != null) {
      _trialDuration = widget.initialTrialDuration;
    }
    if (widget.initialCustomerName != null) {
      _customerName = widget.initialCustomerName;
    }
    _emailController.addListener(_clearError);
    _mobileController.addListener(_clearError);
    _codeController.addListener(_clearError);

    _initializeFlow();

    if (widget.enablePolling) {
      _connectivityPollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!_isLoading &&
            _currentStep != ActivationStep.welcomeTrial &&
            _currentStep != ActivationStep.welcomePaid &&
            mounted) {
          _checkInternetSilently();
        }
      });
    }
  }

  @override
  void dispose() {
    _connectivityPollTimer?.cancel();
    _emailController.removeListener(_clearError);
    _mobileController.removeListener(_clearError);
    _codeController.removeListener(_clearError);
    _emailController.dispose();
    _mobileController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_errorMessage != null) {
      setState(() => _errorMessage = null);
    }
  }

  Future<void> _initializeFlow() async {
    try {
      final db = ref.read(databaseProvider);
      _installationId = await ActivationService.getInstallationId(db);
      _currentLicenseState =
          widget.initialLicenseState ?? await LicenseManager.checkLicense(db);
      final record = await ActivationService.getActivationRecord(db);
      final ent = await EntitlementStorage.getEntitlement();

      if (widget.initialStep != null) {
        _currentStep = widget.initialStep!;
        if (widget.initialCustomerName != null) {
          _customerName = widget.initialCustomerName;
        }
        if (widget.initialTrialDuration != null) {
          _trialDuration = widget.initialTrialDuration;
        }
      } else {
        if (ent != null) {
          _customerName = ent.customerName;
          _accountType = ent.accountType;
          _trialDuration = ent.trialDuration;
        }
        if (record.customerName != null && record.customerName!.isNotEmpty) {
          _customerName = record.customerName;
        }

        if (record.customerEmail != null && record.customerEmail!.isNotEmpty) {
          _emailController.text = record.customerEmail!;
        }
        if (record.customerMobile != null &&
            record.customerMobile!.isNotEmpty) {
          _mobileController.text = record.customerMobile!;
        }

        final savedEmail = await EntitlementStorage.getSavedCustomerEmail();
        final savedMobile = await EntitlementStorage.getSavedCustomerMobile();
        if (_emailController.text.isEmpty &&
            savedEmail != null &&
            savedEmail.isNotEmpty) {
          _emailController.text = savedEmail;
        }
        if (_mobileController.text.isEmpty &&
            savedMobile != null &&
            savedMobile.isNotEmpty) {
          _mobileController.text = savedMobile;
        }

        if ((record.isRequested ||
                (record.requestId != null && record.requestId!.isNotEmpty)) &&
            !record.isActivated) {
          _requestId = record.requestId;
          _customerId = record.customerId;
          _currentStep = ActivationStep.codeEntry;
        }
      }

      if (mounted) {
        setState(() {});
      }

      await _checkInternetSilently();
    } catch (_) {}
  }

  Future<void> _checkInternetSilently() async {
    final online = await ActivationService.checkInternetConnectivity();
    if (!mounted) return;
    if (online != _isOnline) {
      setState(() {
        _isOnline = online;
      });
    }
  }

  // -------------------------------------------------------------
  // STEP 1: VALIDATE CUSTOMER & REQUEST ACTIVATION
  // -------------------------------------------------------------
  Future<void> _handleRequestActivation({bool forceNew = false}) async {
    final email = _emailController.text.trim();
    final mobile = _mobileController.text.trim();

    if (email.isEmpty || mobile.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter both your registered email address and mobile number.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = 'Verifying registered customer details...';
    });

    // 1. Customer Validation API call
    final validationResult = await ActivationService.validateCustomer(
      email,
      mobile,
    );
    if (!mounted) return;

    if (!validationResult.success) {
      setState(() {
        _isLoading = false;
        _statusMessage = null;
        _errorMessage = validationResult.error ?? 'Customer details could not be verified. Please check your registered email and mobile number.';
        if (validationResult.isNetworkError) {
          _isOnline = false;
        }
      });
      return;
    }

    _customerId = validationResult.customerId;

    // 2. Activation Request API call
    setState(() {
      _statusMessage = 'Registering activation request...';
    });

    final db = ref.read(databaseProvider);
    final requestResult = await ActivationService.requestActivation(
      email: email,
      mobile: mobile,
      customerId: _customerId,
      db: db,
      forceNew: forceNew,
    );

    if (!mounted) return;

    if (requestResult.success && requestResult.requestId != null) {
      setState(() {
        _isLoading = false;
        _requestId = requestResult.requestId;
        _customerName =
            requestResult.customerName ??
            validationResult.customerName ??
            _customerName;
        _accountType = requestResult.accountType ?? _accountType;
        _trialDuration = requestResult.trialDuration ?? _trialDuration;
        _isExistingRequest = requestResult.isExisting;
        _currentStep = ActivationStep.codeEntry;
        _statusMessage = null;
        _errorMessage = null;
      });
    } else {
      setState(() {
        _isLoading = false;
        _statusMessage = null;
        _errorMessage =
            requestResult.error ??
            'Unable to connect to the activation server.';
        if (requestResult.isNetworkError) {
          _isOnline = false;
        }
      });
    }
  }

  // -------------------------------------------------------------
  // STEP 2: VERIFY ACTIVATION CODE
  // -------------------------------------------------------------
  Future<void> _handleVerifyCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter your activation code.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = 'Verifying activation code with ZERONNN TECHNOLOGIES...';
    });

    final db = ref.read(databaseProvider);
    final result = await ActivationService.verifyActivationCode(code, db: db);

    if (!mounted) return;

    if (result.success) {
      HapticFeedback.mediumImpact();
      _customerName =
          result.customerName ??
          result.entitlement?.customerName ??
          _customerName;
      _accountType =
          result.accountType ?? result.entitlement?.accountType ?? 'FREE_TRIAL';
      _trialDuration = result.entitlement?.trialDuration ?? _trialDuration;
      final isPaid = _accountType == 'PAID';
      final newState = isPaid
          ? LicenseState.activePaid
          : LicenseState.activeTrial;
      _currentLicenseState = newState;

      // Only show initial onboarding/welcome tutorial on genuinely fresh installs
      final canShowInitialOnboarding = await OnboardingTutorialService.isEligible(
        db,
      );
      if (canShowInitialOnboarding) {
        if (isPaid) {
          await EntitlementStorage.setPaidWelcomeAcknowledged(false);
        } else {
          await EntitlementStorage.setTrialWelcomeAcknowledged(false);
        }
        await EntitlementStorage.setPharmacyOnboardingCompleted(false);
        await EntitlementStorage.setOnboardingTutorialStatus(
          OnboardingTutorialStatus.notStarted,
        );
      } else {
        await EntitlementStorage.setPaidWelcomeAcknowledged(true);
        await EntitlementStorage.setTrialWelcomeAcknowledged(true);
        if (!mounted) return;
        ref.read(welcomePageStateProvider.notifier).state =
            const WelcomePageState(type: ActivationWelcomeType.none);
        ref.read(licenseStateProvider.notifier).state = newState;
        ref.read(appActivatedProvider.notifier).state = true;
        _codeController.clear();
        setState(() {
          _isLoading = false;
          _errorMessage = null;
          _statusMessage = null;
        });
        return;
      }

      // Activate dedicated Welcome Page state
      ref.read(welcomePageStateProvider.notifier).state = WelcomePageState(
        type: isPaid
            ? ActivationWelcomeType.paid
            : ActivationWelcomeType.freeTrial,
        customerName: _customerName,
        trialDuration: _trialDuration,
        entitlement: result.entitlement,
      );

      ref.read(licenseStateProvider.notifier).state = newState;

      // Clear activation code from memory
      _codeController.clear();

      setState(() {
        _isLoading = false;
        _errorMessage = null;
        _statusMessage = null;
        _currentStep = isPaid
            ? ActivationStep.welcomePaid
            : ActivationStep.welcomeTrial;
      });
    } else {
      HapticFeedback.heavyImpact();
      setState(() {
        _isLoading = false;
        _statusMessage = null;
        _errorMessage = result.error ?? 'Invalid activation code.';
        _remainingAttempts = result.remainingAttempts;

        if (result.isNetworkError) {
          _isOnline = false;
        }

        if (result.status == 'expired') {
          _requestId = null;
        }
      });
    }
  }

  Future<void> _handleSyncStatus() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage =
          'Checking activation status with ZERONNN TECHNOLOGIES...';
    });

    final syncResult = await LicenseManager.syncEntitlement(force: true);
    if (!mounted) return;

    if (syncResult.success) {
      final db = ref.read(databaseProvider);
      final updatedState = await LicenseManager.checkLicense(db);
      _currentLicenseState = updatedState;
      _customerName = syncResult.entitlement?.customerName ?? _customerName;

      if (LicenseManager.isAccessPermitted(updatedState)) {
        HapticFeedback.mediumImpact();
        ref.read(licenseStateProvider.notifier).state = updatedState;

        final canShowInitialOnboarding =
            await OnboardingTutorialService.isEligible(db);
        if (!mounted) return;
        if (!canShowInitialOnboarding) {
          await EntitlementStorage.setPaidWelcomeAcknowledged(true);
          await EntitlementStorage.setTrialWelcomeAcknowledged(true);
          if (!mounted) return;
          ref.read(welcomePageStateProvider.notifier).state =
              const WelcomePageState(type: ActivationWelcomeType.none);
          ref.read(appActivatedProvider.notifier).state = true;
          ref.read(postActivationRestoreOfferProvider.notifier).state = false;
          setState(() {
            _isLoading = false;
            _errorMessage = null;
            _statusMessage = null;
          });
          return;
        }

        if (syncResult.accountType == 'PAID') {
          _accountType = 'PAID';
          await EntitlementStorage.setPaidWelcomeAcknowledged(false);
          ref.read(welcomePageStateProvider.notifier).state = WelcomePageState(
            type: ActivationWelcomeType.paid,
            customerName: _customerName,
            trialDuration: syncResult.entitlement?.trialDuration,
            entitlement: syncResult.entitlement,
          );
          setState(() {
            _isLoading = false;
            _errorMessage = null;
            _statusMessage = null;
            _currentStep = ActivationStep.welcomePaid;
          });
        } else if (syncResult.accountType == 'TRIAL') {
          _accountType = 'TRIAL';
          await EntitlementStorage.setTrialWelcomeAcknowledged(false);
          ref.read(welcomePageStateProvider.notifier).state = WelcomePageState(
            type: ActivationWelcomeType.freeTrial,
            customerName: _customerName,
            trialDuration: syncResult.entitlement?.trialDuration,
            entitlement: syncResult.entitlement,
          );
          setState(() {
            _isLoading = false;
            _errorMessage = null;
            _statusMessage = null;
            _currentStep = ActivationStep.welcomeTrial;
          });
        } else {
          ref.read(appActivatedProvider.notifier).state = true;
          // Welcome restore screen removed per requirements; continue directly to main app
          ref.read(postActivationRestoreOfferProvider.notifier).state = false;
          setState(() {
            _isLoading = false;
            _errorMessage = null;
            _statusMessage = null;
          });
        }
        return;
      } else if (syncResult.isExpired) {
        setState(() {
          _isLoading = false;
          _statusMessage = null;
          _errorMessage =
              'Your subscription or trial remains expired on the server. Please contact ${SupportConfig.companyName} support (${SupportConfig.formattedSupportPhone}) for renewal or activation.';
        });
        return;
      }
    }

    if (syncResult.isExpired) {
      setState(() {
        _isLoading = false;
        _statusMessage = null;
        _errorMessage =
            'Your subscription or trial remains expired on the server. Please contact ${SupportConfig.companyName} support (${SupportConfig.formattedSupportPhone}) for renewal or activation.';
      });
    } else {
      setState(() {
        _isLoading = false;
        _statusMessage = null;
        _errorMessage = syncResult.error ?? 'Could not verify updated activation status. Please check your internet connection and retry.';
      });
    }
  }

  Future<void> _handleContinueFromTrialWelcome() async {
    await EntitlementStorage.setTrialWelcomeAcknowledged(true);
    if (!mounted) return;

    await OnboardingTutorialService.startTutorialIfEligible(
      ref,
      ref.read(databaseProvider),
    );
    if (!mounted) return;

    ref.read(welcomePageStateProvider.notifier).state = const WelcomePageState(
      type: ActivationWelcomeType.none,
    );
    ref.read(appActivatedProvider.notifier).state = true;
  }

  Future<void> _handleContinueFromPaidWelcome() async {
    await EntitlementStorage.setPaidWelcomeAcknowledged(true);
    if (!mounted) return;

    await OnboardingTutorialService.startTutorialIfEligible(
      ref,
      ref.read(databaseProvider),
    );
    if (!mounted) return;

    ref.read(welcomePageStateProvider.notifier).state = const WelcomePageState(
      type: ActivationWelcomeType.none,
    );
    ref.read(appActivatedProvider.notifier).state = true;
  }

  Future<void> _handleDownloadBackup() async {
    try {
      final db = ref.read(databaseProvider);
      final service = BackupExportService(db);
      final savedPath = await service.downloadBackupToFile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup saved: ${savedPath.split('/').last}'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup download failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _handleShareBackup() async {
    try {
      final db = ref.read(databaseProvider);
      final service = BackupExportService(db);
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
          SnackBar(
            content: Text('Backup share failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _copyRequestId() {
    if (_requestId != null && _requestId!.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: _requestId!));
      HapticFeedback.selectionClick();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Request ID copied: $_requestId',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          backgroundColor: AppColors.primary,
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool _shouldShowLockedStatusView() {
    if (_showManualCredentials) return false;
    final hasSavedIdentity =
        _emailController.text.trim().isNotEmpty &&
        _mobileController.text.trim().isNotEmpty;
    final isExpiredOrReboot =
        _currentLicenseState == LicenseState.expiredTrial ||
        _currentLicenseState == LicenseState.expiredSubscription ||
        _currentLicenseState == LicenseState.rebootVerificationRequired;
    return hasSavedIdentity && isExpiredOrReboot;
  }

  Widget _buildLockedStatusView() {
    final isReboot =
        _currentLicenseState == LicenseState.rebootVerificationRequired;
    final isSubExpired =
        _currentLicenseState == LicenseState.expiredSubscription;
    final title = isReboot
        ? 'Device Restore Detected'
        : (isSubExpired ? 'Subscription Expired' : 'Free Trial Expired');
    final subtitle = isReboot
        ? 'A quick online verification is required after device restart or restore to resume offline operations.'
        : (isSubExpired
              ? 'Your subscription access has expired. If you have renewed or extended your plan with ${SupportConfig.companyName} (${SupportConfig.formattedSupportPhone}), tap Check Status / Retry below.'
              : 'Your free trial has concluded. If you have contacted ${SupportConfig.companyName} (${SupportConfig.formattedSupportPhone}) to activate your account, tap Check Status / Retry below.');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeaderIcon(),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: InkWell(
            onTap: () async {
              final uri = SupportConfig.phoneUri;
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri);
              }
            },
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.phone,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Customer Care: ${SupportConfig.formattedSupportPhone}',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
                children: [
                  const Icon(
                    LucideIcons.userCheck,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Remembered Customer Account',
                      style: GoogleFonts.outfit(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_customerName != null && _customerName!.isNotEmpty) ...[
                Text(
                  'Customer: $_customerName',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
              ],
              Text(
                'Email: ${_emailController.text}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Mobile: ${_mobileController.text}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildInternetStatusPill(),
        if (_errorMessage != null) ...[
          const SizedBox(height: 16),
          _buildErrorBox(),
        ],
        if (_statusMessage != null && _errorMessage == null) ...[
          const SizedBox(height: 16),
          _buildStatusBox(),
        ],
        const SizedBox(height: 20),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: _isLoading ? null : _handleSyncStatus,
            icon: _isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(LucideIcons.refreshCw, size: 18),
            label: Text(
              _isLoading
                  ? 'CHECKING STATUS...'
                  : (isReboot
                        ? 'VERIFY LICENSE ONLINE'
                        : 'CHECK STATUS / RETRY'),
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              elevation: 0,
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _isLoading
                ? null
                : () {
                    setState(() {
                      _currentStep = ActivationStep.codeEntry;
                    });
                  },
            icon: const Icon(
              LucideIcons.keyRound,
              size: 16,
              color: AppColors.primary,
            ),
            label: Text(
              'Enter Activation Code',
              style: GoogleFonts.outfit(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : _handleDownloadBackup,
                icon: const Icon(
                  LucideIcons.download,
                  size: 13,
                  color: Color(0xFF4B5563),
                ),
                label: Text(
                  'DOWNLOAD BACKUP',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF374151),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : _handleShareBackup,
                icon: const Icon(
                  LucideIcons.share2,
                  size: 13,
                  color: Color(0xFF4B5563),
                ),
                label: Text(
                  'SHARE BACKUP',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF374151),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () {
            setState(() {
              _showManualCredentials = true;
            });
          },
          child: Text(
            'Use different email / mobile number',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppColors.textSecondary,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: TactileCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 32,
                  ),
                  borderRadius: AppRadii.xl,
                  child: _currentStep == ActivationStep.welcomeTrial
                      ? _buildFreeTrialWelcomeView()
                      : _currentStep == ActivationStep.welcomePaid
                      ? _buildPaidWelcomeView()
                      : _currentStep == ActivationStep.credentials
                      ? (_shouldShowLockedStatusView()
                            ? _buildLockedStatusView()
                            : _buildCredentialsView())
                      : _buildCodeEntryView(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFreeTrialWelcomeView() {
    final welcomeText = LicenseManager.formatTrialWelcomeDuration(
      _trialDuration,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeaderIcon(),
        const SizedBox(height: 18),
        Text(
          'Welcome to PharmaPro',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Enjoy your FREE TRIAL',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 18),
        // Dynamic duration highlight badge (e.g. "Enjoy your 30-minute free trial")
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.primaryLight, width: 1.5),
          ),
          child: Text(
            'Enjoy your $welcomeText free trial',
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryDark,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Explore PharmaPro and experience premium medical store management.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'After your trial ends, contact our team to activate your account and continue using PharmaPro.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        if (_customerName != null && _customerName!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  LucideIcons.user,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Registered to: $_customerName',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _handleContinueFromTrialWelcome,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              elevation: 0,
            ),
            child: Text(
              'CONTINUE',
              style: GoogleFonts.outfit(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPaidWelcomeView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF10B981), Color(0xFF0D9488)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(LucideIcons.award, color: Colors.white, size: 36),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Welcome to PharmaPro',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'You are now a full-time PharmaPro customer.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Enjoy the premium experience of medical store management.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13.5,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Enjoy the premium experience of medical store management with PharmaPro.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppColors.primary,
            height: 1.35,
          ),
        ),
        if (_customerName != null && _customerName!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(color: AppColors.primaryLight),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  LucideIcons.checkCircle2,
                  size: 14,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Full License: $_customerName',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _handleContinueFromPaidWelcome,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              elevation: 0,
            ),
            child: Text(
              'CONTINUE',
              style: GoogleFonts.outfit(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpiredBanner() {
    if (_currentLicenseState == LicenseState.expiredSubscription) {
      return _buildExpiredSubscriptionBanner();
    }
    return _buildExpiredTrialBanner();
  }

  Widget _buildExpiredSubscriptionBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: const Color(0xFFF87171)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                LucideIcons.alertTriangle,
                color: Color(0xFFDC2626),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Subscription Expired',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Your subscription access has expired. If you have renewed or extended your plan with ${SupportConfig.companyName} (${SupportConfig.formattedSupportPhone}), click below to check status or enter your renewal activation code.',
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: const Color(0xFF7F1D1D),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: OutlinedButton.icon(
              onPressed: _isLoading ? null : _handleSyncStatus,
              icon: const Icon(
                LucideIcons.refreshCw,
                size: 15,
                color: Color(0xFF991B1B),
              ),
              label: Text(
                'CHECK YOUR STATUS / RENEWAL',
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF991B1B),
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFF87171), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                backgroundColor: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isLoading ? null : _handleDownloadBackup,
                  icon: const Icon(
                    LucideIcons.download,
                    size: 13,
                    color: Color(0xFF4B5563),
                  ),
                  label: Text(
                    'DOWNLOAD BACKUP',
                    style: GoogleFonts.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF374151),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isLoading ? null : _handleShareBackup,
                  icon: const Icon(
                    LucideIcons.share2,
                    size: 13,
                    color: Color(0xFF4B5563),
                  ),
                  label: Text(
                    'SHARE BACKUP',
                    style: GoogleFonts.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF374151),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExpiredTrialBanner() {
    final trialDur = LicenseManager.formatTrialWelcomeDuration(_trialDuration);

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: const Color(0xFFF87171)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                LucideIcons.alertTriangle,
                color: Color(0xFFDC2626),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Free Trial Expired',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Your $trialDur free trial has concluded. If you have contacted ZERONNN TECHNOLOGIES to activate your account, click below or enter your new activation code.',
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: const Color(0xFF7F1D1D),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: OutlinedButton.icon(
              onPressed: _isLoading ? null : _handleSyncStatus,
              icon: const Icon(
                LucideIcons.refreshCw,
                size: 15,
                color: Color(0xFF991B1B),
              ),
              label: Text(
                'CHECK YOUR STATUS',
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF991B1B),
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFF87171), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                backgroundColor: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isLoading ? null : _handleDownloadBackup,
                  icon: const Icon(
                    LucideIcons.download,
                    size: 13,
                    color: Color(0xFF4B5563),
                  ),
                  label: Text(
                    'DOWNLOAD BACKUP',
                    style: GoogleFonts.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF374151),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isLoading ? null : _handleShareBackup,
                  icon: const Icon(
                    LucideIcons.share2,
                    size: 13,
                    color: Color(0xFF4B5563),
                  ),
                  label: Text(
                    'SHARE BACKUP',
                    style: GoogleFonts.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF374151),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: OutlinedButton.icon(
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Backup restore is disabled. An active license or trial is required.',
                    ),
                    backgroundColor: AppColors.error,
                  ),
                );
              },
              icon: const Icon(
                LucideIcons.lock,
                size: 13,
                color: Color(0xFF9CA3AF),
              ),
              label: Text(
                'RESTORE BACKUP [LOCKED]',
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF6B7280),
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFE5E7EB)),
                backgroundColor: const Color(0xFFF3F4F6),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------
  // STATE 1: NOT ACTIVATED (CREDENTIALS FORM)
  // -------------------------------------------------------------
  Widget _buildCredentialsView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_currentLicenseState == LicenseState.expiredTrial ||
            _currentLicenseState == LicenseState.expiredSubscription)
          _buildExpiredBanner(),
        _buildHeaderIcon(),
        const SizedBox(height: 18),
        Text(
          'Activate PharmaPro',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'First-Time Activation',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Enter the email address and mobile number registered with ZERONNN TECHNOLOGIES.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 18),

        // Network Status Pill
        _buildInternetStatusPill(),
        const SizedBox(height: 20),

        // Email Address Field
        Text(
          'Email Address',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
          decoration: const InputDecoration(
            prefixIcon: Icon(
              LucideIcons.mail,
              size: 18,
              color: AppColors.primary,
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Mobile Number Field
        Text(
          'Mobile Number',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _mobileController,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleRequestActivation(),
          style: GoogleFonts.jetBrainsMono(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
          decoration: const InputDecoration(
            prefixIcon: Icon(
              LucideIcons.phone,
              size: 18,
              color: AppColors.primary,
            ),
          ),
        ),

        // Error message if any
        if (_errorMessage != null) ...[
          const SizedBox(height: 16),
          _buildErrorBox(),
        ],

        // Status message if any
        if (_statusMessage != null && _errorMessage == null) ...[
          const SizedBox(height: 16),
          _buildStatusBox(),
        ],

        const SizedBox(height: 24),

        // Request Activation Button
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _isLoading ? null : () => _handleRequestActivation(),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              elevation: 0,
            ),
            child: _isLoading
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'VERIFYING DETAILS...',
                        style: GoogleFonts.outfit(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.arrowRight, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'REQUEST ACTIVATION',
                          style: GoogleFonts.outfit(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
          ),
        ),

        const SizedBox(height: 18),
        _buildOfflineAssurance(),
      ],
    );
  }

  // -------------------------------------------------------------
  // STATE 2: REQUEST CREATED (CODE ENTRY VIEW)
  // -------------------------------------------------------------
  Widget _buildCodeEntryView() {
    final isExpired = _errorMessage?.toLowerCase().contains('expired') ?? false;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_currentLicenseState == LicenseState.expiredTrial ||
            _currentLicenseState == LicenseState.expiredSubscription)
          _buildExpiredBanner(),
        _buildHeaderIcon(),
        const SizedBox(height: 18),
        Text(
          'Enter Activation Code',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _isExistingRequest
              ? 'Existing Activation Request Found'
              : 'Activation Request Created',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 18),

        // Request ID Card
        _buildRequestIdCard(),
        const SizedBox(height: 20),

        // Activation Code Label
        Text(
          'Activation Code',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),

        // Activation Code Field [ ____-____ ]
        TextField(
          controller: _codeController,
          obscureText: _obscureCode,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleVerifyCode(),
          style: GoogleFonts.jetBrainsMono(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            color: AppColors.textPrimary,
          ),
          decoration: InputDecoration(
            hintText: 'XXXX-XXXX',
            hintStyle: GoogleFonts.jetBrainsMono(
              fontSize: 14,
              color: AppColors.textMuted,
              letterSpacing: 1.5,
            ),
            prefixIcon: const Icon(
              LucideIcons.keyRound,
              size: 18,
              color: AppColors.primary,
            ),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_codeController.text.isNotEmpty)
                  IconButton(
                    icon: const Icon(
                      LucideIcons.x,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                    onPressed: () {
                      _codeController.clear();
                      setState(() => _errorMessage = null);
                    },
                  ),
                IconButton(
                  icon: Icon(
                    _obscureCode ? LucideIcons.eyeOff : LucideIcons.eye,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: () => setState(() => _obscureCode = !_obscureCode),
                ),
              ],
            ),
          ),
        ),

        // Error message if any
        if (_errorMessage != null) ...[
          const SizedBox(height: 14),
          _buildErrorBox(),
        ],

        // Status message if any
        if (_statusMessage != null && _errorMessage == null) ...[
          const SizedBox(height: 14),
          _buildStatusBox(),
        ],

        const SizedBox(height: 22),

        // Primary Activate Button (or Request New Activation if expired)
        if (isExpired || _requestId == null)
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isLoading
                  ? null
                  : () {
                      setState(() {
                        _currentStep = ActivationStep.credentials;
                        _errorMessage = null;
                      });
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: Text(
                'REQUEST NEW ACTIVATION',
                style: GoogleFonts.outfit(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )
        else
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isLoading ? null : _handleVerifyCode,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                elevation: 0,
              ),
              child: _isLoading
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'VERIFYING...',
                          style: GoogleFonts.outfit(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(LucideIcons.shieldCheck, size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'ACTIVATE PHARMAPRO',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
            ),
          ),

        const SizedBox(height: 14),

        // Option to edit credentials / go back
        Center(
          child: TextButton.icon(
            onPressed: () {
              setState(() {
                _currentStep = ActivationStep.credentials;
                _errorMessage = null;
                _statusMessage = null;
              });
            },
            icon: const Icon(
              LucideIcons.arrowLeft,
              size: 14,
              color: AppColors.textSecondary,
            ),
            label: Text(
              'Change Email or Mobile',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),

        const SizedBox(height: 12),
        _buildOfflineAssurance(),
      ],
    );
  }

  // -------------------------------------------------------------
  // REUSABLE SUB-WIDGETS
  // -------------------------------------------------------------
  Widget _buildHeaderIcon() {
    return Center(
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.28),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.asset(
          'assets/images/app_logo_square.png',
          width: 72,
          height: 72,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF10B981), Color(0xFF0D9488)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(
              LucideIcons.shieldCheck,
              color: Colors.white,
              size: 36,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInternetStatusPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _isOnline ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: _isOnline ? const Color(0xFF86EFAC) : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _isOnline
                  ? const Color(0xFF16A34A)
                  : const Color(0xFFD97706),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _isCheckingInternet
                  ? 'Checking internet connection...'
                  : _isOnline
                  ? 'Internet: Connected'
                  : 'Internet: Disconnected (Connection required)',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _isOnline
                    ? const Color(0xFF166534)
                    : const Color(0xFF92400E),
              ),
            ),
          ),
          if (!_isOnline)
            InkWell(
              onTap: () async {
                setState(() => _isCheckingInternet = true);
                await _checkInternetSilently();
                setState(() => _isCheckingInternet = false);
              },
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  'Retry',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFB45309),
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRequestIdCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_customerName != null && _customerName!.isNotEmpty) ...[
            Text(
              'CUSTOMER',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _customerName!,
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'REQUEST ID',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: AppColors.textSecondary,
                ),
              ),
              if (_requestId != null && _requestId!.isNotEmpty)
                InkWell(
                  onTap: _copyRequestId,
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.copy,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Copy',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_requestId != null && _requestId!.isNotEmpty) ...[
            Text(
              _requestId!,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Please contact ZERONNN TECHNOLOGIES or your authorized agent and provide this Request ID.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
          ] else ...[
            Text(
              'No active Request ID',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorBox() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.errorBg,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(LucideIcons.alertCircle, color: AppColors.error, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _errorMessage!,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.error,
                    height: 1.35,
                  ),
                ),
                if (_remainingAttempts != null && _remainingAttempts! > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Attempts remaining: $_remainingAttempts',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBox() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.primaryLight),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.info, color: AppColors.primary, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _statusMessage!,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppColors.primaryDark,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOfflineAssurance() {
    return Column(
      children: [
        Text(
          'Activation is required only once.\nAfter activation, PharmaPro operates 100% offline.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            color: AppColors.textMuted,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: AppColors.primaryVibrant.withValues(alpha: 0.2),
            ),
          ),
          child: Column(
            children: [
              Text(
                'Need help? You can either call us directly or consult your agent:',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: () async {
                  final uri = SupportConfig.phoneUri;
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.phoneCall,
                        size: 14,
                        color: AppColors.primaryDark,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        SupportConfig.formattedSupportPhone,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 32,
                    height: 1,
                    color: AppColors.primaryDark.withValues(alpha: 0.2),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      'OR',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  Container(
                    width: 32,
                    height: 1,
                    color: AppColors.primaryDark.withValues(alpha: 0.2),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Consult the PharmaPro agent who assisted you during onboarding',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (_installationId != null && _installationId!.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Installation ID: $_installationId',
            textAlign: TextAlign.center,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 10,
              color: AppColors.textMuted.withValues(alpha: 0.7),
            ),
          ),
        ],
      ],
    );
  }
}
