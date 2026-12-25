import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/providers/app_providers.dart';
import '../../core/services/activation_service.dart';
import '../../core/services/entitlement_storage.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/onboarding_tutorial_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';

/// Full-screen, dedicated post-activation Welcome Page.
/// Serves as the authoritative visual state between successful activation/upgrade
/// and entry into the normal PharmaPro application.
class WelcomePageScreen extends ConsumerStatefulWidget {
  final WelcomePageState? welcomeState;
  final VoidCallback? onContinue;

  const WelcomePageScreen({super.key, this.welcomeState, this.onContinue});

  @override
  ConsumerState<WelcomePageScreen> createState() => _WelcomePageScreenState();
}

class _WelcomePageScreenState extends ConsumerState<WelcomePageScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    );
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0.0, 0.04), end: Offset.zero).animate(
          CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
        );
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  Future<void> _handleContinue(WelcomePageState state) async {
    if (_isDismissing) return;
    HapticFeedback.mediumImpact();

    try {
      if (state.type == ActivationWelcomeType.freeTrial) {
        await EntitlementStorage.setTrialWelcomeAcknowledged(true);
      } else if (state.type == ActivationWelcomeType.paid) {
        await EntitlementStorage.setPaidWelcomeAcknowledged(true);
      }
    } catch (e) {
      debugPrint('WelcomePageScreen: error saving acknowledgment: $e');
    }

    if (!mounted) return;

    // Start the interactive onboarding tutorial ONLY on genuine initial install/reinstall
    await OnboardingTutorialService.startTutorialIfEligible(
      ref,
      ref.read(databaseProvider),
    );

    if (!mounted) return;
    setState(() => _isDismissing = true);

    ref.read(appActivatedProvider.notifier).state = true;
    ref.read(welcomePageStateProvider.notifier).state = const WelcomePageState(
      type: ActivationWelcomeType.none,
    );
    // Welcome restore screen removed per requirements; continue directly to main app
    ref.read(postActivationRestoreOfferProvider.notifier).state = false;

    widget.onContinue?.call();
  }

  @override
  Widget build(BuildContext context) {
    final WelcomePageState state =
        widget.welcomeState ?? ref.watch(welcomePageStateProvider);
    final isPaid = state.type == ActivationWelcomeType.paid;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: SlideTransition(
                position: _slideAnimation,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 24,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // PharmaPro Brand Header Badge
                        _buildBrandLogo(isPaid),
                        const SizedBox(height: 20),

                        // Main Card Container
                        TactileCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 26,
                            vertical: 28,
                          ),
                          borderRadius: AppRadii.xl,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Title
                              Text(
                                'Welcome to PharmaPro',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.outfit(
                                  fontSize: 25,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 6),

                              if (!isPaid) ...[
                                _buildTrialContent(state),
                              ] else ...[
                                _buildPaidContent(state),
                              ],

                              // Registered Store Badge (if available)
                              if (state.customerName != null &&
                                  state.customerName!.trim().isNotEmpty) ...[
                                const SizedBox(height: 18),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceElevated,
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.md,
                                    ),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        LucideIcons.store,
                                        size: 15,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Registered to: ${state.customerName}',
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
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

                              const SizedBox(height: 28),

                              // Clear, Prominent CONTINUE Button
                              SizedBox(
                                height: 50,
                                child: ElevatedButton(
                                  onPressed: _isDismissing
                                      ? null
                                      : () => _handleContinue(state),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primary,
                                    foregroundColor: Colors.white,
                                    disabledBackgroundColor: AppColors.primary
                                        .withValues(alpha: 0.6),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                    ),
                                    elevation: 2,
                                    shadowColor: AppColors.primary.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        'CONTINUE',
                                        style: GoogleFonts.outfit(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Icon(
                                        LucideIcons.arrowRight,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrandLogo(bool isPaid) {
    return Center(
      child: Column(
        children: [
          Container(
            width: 82,
            height: 82,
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
              width: 82,
              height: 82,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => Image.asset(
                'assets/images/app_logo_square.png',
                width: 82,
                height: 82,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'PHARMAPRO',
            style: GoogleFonts.outfit(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              letterSpacing: 2.2,
              color: AppColors.primaryLight,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Smart Store Medical Management',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrialContent(WelcomePageState state) {
    // Dynamic trial duration obtained authoritative from server entitlement
    final rawDuration = state.trialDuration ?? state.entitlement?.trialDuration;
    final welcomeText = LicenseManager.formatTrialWelcomeDuration(
      rawDuration,
      trialStartedAt: state.entitlement?.trialStartDateTime,
      trialExpiresAt: state.entitlement?.trialExpiresDateTime,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Enjoy your free trial',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 18),

        // Dynamic Duration Highlight Card
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.primaryLight, width: 1.5),
          ),
          child: Column(
            children: [
              Text(
                'Enjoy your $welcomeText free trial',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    LucideIcons.clock,
                    size: 13,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      'Full access active for $welcomeText',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Premium Experience Reassurance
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
        const SizedBox(height: 4),
        Text(
          'Explore PharmaPro and enjoy the premium experience of medical store management.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: AppColors.primaryLight,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 12),

        // Post-trial Information
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(LucideIcons.info, size: 16, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'After your free trial ends, contact our team to activate your account and continue using PharmaPro.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPaidContent(WelcomePageState state) {
    final ent = state.entitlement;
    final isPermanent = ent?.isPermanentlyPaid ?? true;
    final planTitle = ent != null
        ? ent.displayPlanName
        : 'Full Account Activated';
    final expiryFormatted = ent?.subscriptionExpiresAt != null
        ? LicenseManager.formatKolkataDate(ent!.subscriptionExpiresAt)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'You are now a full-time PharmaPro customer.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 18),

        // Paid Plan Highlight Card
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: AppColors.primaryLight, width: 1.5),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    LucideIcons.checkCircle2,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      planTitle,
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (expiryFormatted != null && !isPermanent) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: AppColors.primaryLight.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.calendarCheck,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Access valid until: $expiryFormatted',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryDark,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                'Enjoy the premium experience of medical store management with PharmaPro.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryDark,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Key Lifetime Features
        _buildFeatureItem(
          icon: LucideIcons.wifiOff,
          title: '100% Offline Medical Management',
          subtitle: 'Billing, inventory & batches operate completely offline without internet.',
        ),
        const SizedBox(height: 8),
        _buildFeatureItem(
          icon: LucideIcons.database,
          title: 'Permanent Data Ownership',
          subtitle: 'Your medical records and sales data stay securely on your local device.',
        ),
      ],
    );
  }

  Widget _buildFeatureItem({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
