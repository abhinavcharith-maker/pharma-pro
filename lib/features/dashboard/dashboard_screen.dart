import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart'
    show RecentActivityItem, UnseenNotificationCounts;
import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/onboarding_tutorial_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../../core/widgets/spotlight_tutorial_overlay.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  final ValueNotifier<double> _overscrollNotifier = ValueNotifier<double>(0.0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final isPermitted = ref.read(licenseStateProvider).isAccessPermitted;
      if (isPermitted && mounted) {
        await OnboardingTutorialService.startTutorialIfEligible(
          ref,
          ref.read(databaseProvider),
        );
      }
    });
  }

  @override
  void dispose() {
    _overscrollNotifier.dispose();
    super.dispose();
  }

  void _showNotificationPanel(
    BuildContext context,
    UnseenNotificationCounts? unseenCounts,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NotificationCategoryPanel(
        unseenCounts: unseenCounts,
        onCategorySelected: (category) {
          Navigator.pop(ctx);
          ref.read(databaseProvider).markReminderCategoryAsSeen(category);
          if (context.mounted) {
            context.push('/notifications?category=$category');
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(storeSettingsStreamProvider);
    final unseenCountsAsync = ref.watch(unseenNotificationCountsStreamProvider);
    final totalCountsAsync = ref.watch(notificationCountsStreamProvider);

    final store = settingsAsync.asData?.value;
    final unseenCounts = unseenCountsAsync.asData?.value;
    final totalCounts = totalCountsAsync.asData?.value;
    final countdown = ref.watch(subscriptionCountdownProvider).asData?.value;
    final tutorialStep = ref.watch(onboardingTutorialStepProvider);

    final scaffold = Scaffold(
      backgroundColor: AppColors.background,
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis == Axis.vertical) {
            final pixels = notification.metrics.pixels;
            final overscroll = pixels < 0 ? -pixels : 0.0;
            if (_overscrollNotifier.value != overscroll) {
              _overscrollNotifier.value = overscroll;
            }
          }
          return false;
        },
        child: Stack(
          children: [
            // Top green overscroll background: ONLY rendered when pulling downward past the top (§3, §4)
            ValueListenableBuilder<double>(
              valueListenable: _overscrollNotifier,
              builder: (context, overscroll, _) {
                if (overscroll <= 0) return const SizedBox.shrink();
                return Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: overscroll + 12,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: AppColors.heroGradient,
                    ),
                  ),
                );
              },
            ),
            CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                // -----------------------------------------------------------
                // TOP HERO APP BAR & PHARMACY IDENTITY
                // -----------------------------------------------------------
                SliverToBoxAdapter(
                  child: Container(
                    padding: EdgeInsets.only(
                      top: MediaQuery.of(context).padding.top + 16,
                      bottom: 24,
                      left: 20,
                      right: 20,
                    ),
                    decoration: const BoxDecoration(
                      gradient: AppColors.heroGradient,
                      borderRadius: BorderRadius.only(
                        bottomLeft: Radius.circular(28),
                        bottomRight: Radius.circular(28),
                      ),
                      boxShadow: AppShadows.elevated,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Store Avatar & Title
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF005AD7),
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.12,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                clipBehavior: Clip.antiAlias,
                                padding: EdgeInsets.zero,
                                child: Image.asset(
                                  'assets/images/app_logo_circle.png',
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  errorBuilder: (context, error, stackTrace) =>
                                      Container(
                                        color: Colors.white.withValues(
                                          alpha: 0.12,
                                        ),
                                        child: const Icon(
                                          LucideIcons.cross,
                                          color: AppColors.cyanVibrant,
                                          size: 24,
                                        ),
                                      ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      store?.storeName ?? 'Pharma Pro',
                                      style: GoogleFonts.outfit(
                                        fontSize: 21,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        letterSpacing: -0.3,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        Consumer(
                                          builder: (context, ref, _) {
                                            final isOnline = ref.watch(
                                              zeronnnConnectionStatusProvider,
                                            );
                                            return AnimatedContainer(
                                              duration: const Duration(
                                                milliseconds: 300,
                                              ),
                                              width: 7,
                                              height: 7,
                                              decoration: BoxDecoration(
                                                color: isOnline
                                                    ? AppColors.success
                                                    : const Color(0xFFEF4444),
                                                shape: BoxShape.circle,
                                              ),
                                            );
                                          },
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Zeronnn Technologies',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.white.withValues(
                                              alpha: 0.85,
                                            ),
                                            letterSpacing: 0.2,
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
                        // Actions: Notification & Profile
                        Row(
                          children: [
                            // Dynamic Notification Bell (Unseen Alert Events)
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                IconButton(
                                  onPressed: () => _showNotificationPanel(
                                    context,
                                    unseenCounts,
                                  ),
                                  icon: const Icon(
                                    LucideIcons.bell,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                  tooltip: 'Operational Reminders',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white.withValues(
                                      alpha: 0.12,
                                    ),
                                    shape: const CircleBorder(),
                                  ),
                                ),
                                if (unseenCounts != null &&
                                    unseenCounts.total > 0)
                                  Positioned(
                                    top: 2,
                                    right: 2,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.error,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppColors.primaryDark,
                                          width: 2,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppColors.error.withValues(
                                              alpha: 0.5,
                                            ),
                                            blurRadius: 4,
                                            offset: const Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                      constraints: const BoxConstraints(
                                        minWidth: 18,
                                        minHeight: 18,
                                      ),
                                      child: Text(
                                        '${unseenCounts.total > 99 ? '99+' : unseenCounts.total}',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              key: OnboardingTutorialKeys.settingsButtonKey,
                              onPressed: () {
                                if (!context.mounted) return;
                                HapticFeedback.lightImpact();
                                context.push('/profile');
                              },
                              icon: const Icon(
                                LucideIcons.settings,
                                color: Colors.white,
                                size: 22,
                              ),
                              tooltip: 'Store Profile & Settings',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.12,
                                ),
                                shape: const CircleBorder(),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                if (countdown != null &&
                    (countdown.isExpiringSoon || countdown.isExpired))
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: InkWell(
                        onTap: () => context.push('/profile'),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: countdown.isExpired
                                ? AppColors.error.withValues(alpha: 0.1)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: countdown.isExpired
                                  ? AppColors.error.withValues(alpha: 0.4)
                                  : const Color(0xFFF59E0B),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                countdown.isExpired
                                    ? Icons.error_outline_rounded
                                    : Icons.schedule_rounded,
                                color: countdown.isExpired
                                    ? AppColors.error
                                    : const Color(0xFFB45309),
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      countdown.message,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: countdown.isExpired
                                            ? AppColors.error
                                            : const Color(0xFF92400E),
                                      ),
                                    ),
                                    Text(
                                      countdown.isExpired
                                          ? 'Renew your subscription to maintain uninterrupted access'
                                          : 'Tap to view subscription details and renewal options',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: countdown.isExpired
                                            ? AppColors.error
                                            : const Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: countdown.isExpired
                                    ? AppColors.error
                                    : const Color(0xFF92400E),
                                size: 18,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // -----------------------------------------------------------
                // LIVE INVENTORY ALERT COUNTERS (§9)
                // -----------------------------------------------------------
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Operational Alerts',
                              style: GoogleFonts.outfit(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => context.push('/notifications'),
                              icon: const Icon(
                                LucideIcons.arrowRight,
                                size: 14,
                              ),
                              label: const Text('View All'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.primaryVibrant,
                                textStyle: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // 4 Dynamic Alert Cards
                        Row(
                          children: [
                            // Out of stock
                            Expanded(
                              child: _buildAlertPill(
                                context: context,
                                label: 'Out of Stock',
                                count: totalCounts?.outOfStock ?? 0,
                                color: AppColors.outOfStock,
                                bgColor: AppColors.outOfStockBg,
                                icon: LucideIcons.alertCircle,
                                onTap: () => context.push(
                                  '/notifications?category=outOfStock',
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            // Low stock
                            Expanded(
                              child: _buildAlertPill(
                                context: context,
                                label: 'Low Stock',
                                count: totalCounts?.lowStock ?? 0,
                                color: AppColors.lowStock,
                                bgColor: AppColors.lowStockBg,
                                icon: LucideIcons.alertTriangle,
                                onTap: () => context.push(
                                  '/notifications?category=lowStock',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            // Expiring Soon
                            Expanded(
                              child: _buildAlertPill(
                                context: context,
                                label: 'Expiring Soon',
                                count: totalCounts?.expiringSoon ?? 0,
                                color: AppColors.expiringSoon,
                                bgColor: AppColors.expiringSoonBg,
                                icon: LucideIcons.clock,
                                onTap: () => context.push(
                                  '/notifications?category=expiringSoon',
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            // Expired
                            Expanded(
                              child: _buildAlertPill(
                                context: context,
                                label: 'Expired',
                                count: totalCounts?.expired ?? 0,
                                color: AppColors.expired,
                                bgColor: AppColors.expiredBg,
                                icon: LucideIcons.ban,
                                onTap: () => context.push(
                                  '/notifications?category=expired',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                // -----------------------------------------------------------
                // FOUR PRIMARY WORKFLOW CARDS (§10)
                // -----------------------------------------------------------
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                    child: Text(
                      'Primary Workflows',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),

                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverGrid.count(
                    crossAxisCount: 2,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                    childAspectRatio: MediaQuery.sizeOf(context).width < 360
                        ? 0.98
                        : (MediaQuery.sizeOf(context).width < 400
                              ? 1.02
                              : 1.06),
                    children: [
                      // 1. SELL MEDICINES (§11, §12)
                      DashboardActionCard(
                        title: 'Sell Medicines',
                        icon: LucideIcons.pill,
                        gradient: const LinearGradient(
                          colors: [Color(0xFF00897B), Color(0xFF004D40)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        iconColor: const Color(0xFF00897B),
                        onTap: () => navigateToPrimarySection(
                          ref,
                          context,
                          1,
                          focusSellSearch: true,
                        ),
                      ),
                      // 2. STOCK MANAGEMENT (§11, §12)
                      DashboardActionCard(
                        title: 'Stock Management',
                        icon: LucideIcons.boxes,
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0284C7), Color(0xFF0369A1)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        iconColor: const Color(0xFF0284C7),
                        onTap: () => navigateToPrimarySection(
                          ref,
                          context,
                          2,
                          resetStockManagement: true,
                        ),
                      ),
                      // 3. SUPPLIER MANAGEMENT (§11, §12)
                      DashboardActionCard(
                        title: 'Supplier Management',
                        icon: LucideIcons.truck,
                        gradient: const LinearGradient(
                          colors: [Color(0xFF6366F1), Color(0xFF4338CA)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        iconColor: const Color(0xFF6366F1),
                        onTap: () => navigateToPrimarySection(ref, context, 3),
                      ),
                      // 4. REPORTS AND BACKUP (§11, §12)
                      DashboardActionCard(
                        title: 'Reports and Backup',
                        icon: LucideIcons.barChart3,
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0D9488), Color(0xFF0F766E)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        iconColor: const Color(0xFF0D9488),
                        onTap: () => navigateToPrimarySection(ref, context, 4),
                      ),
                    ],
                  ),
                ),

                // -----------------------------------------------------------
                // RECENT CHANGES SECTION (§15, §16, §17, §18, §19, §20, §21, §22)
                // Replaces Inventory Highlights. Shows only the latest 10 real application actions.
                // -----------------------------------------------------------
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 26, 20, 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.history,
                              size: 20,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Recent Changes',
                              style: GoogleFonts.outfit(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.full),
                          ),
                          child: Text(
                            'Latest 20',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                ref
                    .watch(recentActivitiesStreamProvider)
                    .when(
                      data: (activities) {
                        if (activities.isEmpty) {
                          return SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                  horizontal: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.lg,
                                  ),
                                  border: Border.all(color: AppColors.border),
                                  boxShadow: AppShadows.soft,
                                ),
                                child: Column(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: const BoxDecoration(
                                        color: AppColors.surfaceElevated,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        LucideIcons.clock,
                                        size: 22,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'No Recent Changes Yet',
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Actions like creating medicines, adding stock, and completing sales will appear here.',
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

                        return SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final item = activities[index];
                              final style = _getActivityStyle(item.actionType);

                              return RepaintBoundary(
                                key: ValueKey(item.id),
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.md,
                                      ),
                                      onTap: () =>
                                          _showRecentActivityDetailSheet(
                                            context,
                                            item,
                                            style,
                                          ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.surface,
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.md,
                                          ),
                                          border: Border.all(
                                            color: AppColors.border,
                                          ),
                                          boxShadow: AppShadows.soft,
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                color: style.bgColor,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      AppRadii.sm,
                                                    ),
                                              ),
                                              child: Icon(
                                                style.icon,
                                                color: style.color,
                                                size: 18,
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.description,
                                                    style: GoogleFonts.inter(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          AppColors.textPrimary,
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    _formatRelativeTime(
                                                      item.createdAt,
                                                    ),
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color:
                                                          AppColors.textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const Icon(
                                              LucideIcons.chevronRight,
                                              size: 14,
                                              color: AppColors.textMuted,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }, childCount: activities.length),
                          ),
                        );
                      },
                      loading: () => const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ),
                      error: (err, _) => SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Center(
                            child: Text('Error loading activity: $err'),
                          ),
                        ),
                      ),
                    ),

                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            ),
          ],
        ),
      ),
    );

    if (tutorialStep == OnboardingTutorialStep.settingsButton) {
      return Stack(
        children: [
          scaffold,
          SpotlightTutorialOverlay(
            targetKey: OnboardingTutorialKeys.settingsButtonKey,
            stepBadge: 'Step 1 of 4',
            title: 'Set Up Your Pharmacy',
            instruction:
                "Let's set up your pharmacy. First, open Settings to enter your pharmacy information.",
            nextActionLabel: 'Open Settings',
            onNextAction: () {
              HapticFeedback.lightImpact();
              context.push('/profile');
            },
            onSkip: () => OnboardingTutorialService.skipTutorial(
              ref,
              db: ref.read(databaseProvider),
            ),
          ),
        ],
      );
    }

    return scaffold;
  }

  String _formatRelativeTime(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);

    if (diff.inSeconds < 45) {
      return 'Just now';
    } else if (diff.inMinutes < 60) {
      final m = diff.inMinutes;
      return '$m min${m > 1 ? 's' : ''} ago';
    } else if (diff.inHours < 24) {
      final h = diff.inHours;
      return '$h hr${h > 1 ? 's' : ''} ago';
    } else if (diff.inDays < 7) {
      final d = diff.inDays;
      return d == 1 ? 'Yesterday' : '$d days ago';
    } else {
      return DateFormat('dd MMM, hh:mm a').format(dateTime);
    }
  }

  ({IconData icon, Color color, Color bgColor}) _getActivityStyle(
    String actionType,
  ) {
    switch (actionType) {
      case 'medicine_create':
        return (
          icon: LucideIcons.pill,
          color: AppColors.primary,
          bgColor: AppColors.primarySoft,
        );
      case 'stock_add':
        return (
          icon: LucideIcons.packagePlus,
          color: const Color(0xFF0284C7),
          bgColor: const Color(0xFFE0F2FE),
        );
      case 'medicine_edit':
        return (
          icon: LucideIcons.pencil,
          color: const Color(0xFFD97706),
          bgColor: const Color(0xFFFEF3C7),
        );
      case 'medicine_delete':
        return (
          icon: LucideIcons.trash2,
          color: const Color(0xFFEF4444),
          bgColor: const Color(0xFFFEE2E2),
        );
      case 'batch_create':
        return (
          icon: LucideIcons.boxes,
          color: const Color(0xFF9333EA),
          bgColor: const Color(0xFFF3E8FF),
        );
      case 'batch_delete':
        return (
          icon: LucideIcons.trash2,
          color: const Color(0xFFEF4444),
          bgColor: const Color(0xFFFEE2E2),
        );
      case 'supplier_add':
        return (
          icon: LucideIcons.userPlus,
          color: const Color(0xFF0284C7),
          bgColor: const Color(0xFFE0F2FE),
        );
      case 'supplier_edit':
        return (
          icon: LucideIcons.userCheck,
          color: const Color(0xFFD97706),
          bgColor: const Color(0xFFFEF3C7),
        );
      case 'supplier_delete':
        return (
          icon: LucideIcons.userMinus,
          color: const Color(0xFFEF4444),
          bgColor: const Color(0xFFFEE2E2),
        );
      case 'sale':
        return (
          icon: LucideIcons.shoppingBag,
          color: const Color(0xFF10B981),
          bgColor: const Color(0xFFECFDF5),
        );
      case 'purchase':
        return (
          icon: LucideIcons.truck,
          color: const Color(0xFFF59E0B),
          bgColor: const Color(0xFFFFFBEB),
        );
      default:
        return (
          icon: LucideIcons.activity,
          color: AppColors.primary,
          bgColor: AppColors.primarySoft,
        );
    }
  }

  Widget _buildAlertPill({
    required BuildContext context,
    required String label,
    required int count,
    required Color color,
    required Color bgColor,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return TactileCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: AppRadii.lg,
      color: bgColor,
      border: Border.all(color: color.withValues(alpha: 0.25), width: 1.2),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count',
                  style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: color,
                    height: 1.1,
                  ),
                ),
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Icon(
            LucideIcons.chevronRight,
            size: 14,
            color: color.withValues(alpha: 0.6),
          ),
        ],
      ),
    );
  }

  void _showRecentActivityDetailSheet(
    BuildContext context,
    RecentActivityItem item,
    ({IconData icon, Color color, Color bgColor}) style,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.viewPaddingOf(ctx).bottom;
        final dateFormat = DateFormat('dd MMM yyyy, hh:mm a');

        // Parse metadata if present
        Map<String, dynamic>? parsedJson;
        if (item.metadata != null && item.metadata!.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(item.metadata!.trim());
            if (decoded is Map<String, dynamic>) {
              parsedJson = decoded;
            }
          } catch (_) {}
        }

        return Container(
          padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 20)),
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
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: style.bgColor,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: Icon(style.icon, color: style.color, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.actionType.replaceAll('_', ' ').toUpperCase(),
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: style.color,
                          ),
                        ),
                        Text(
                          dateFormat.format(item.createdAt),
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textMuted,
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
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 14),
              Text(
                'Activity Description',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.description,
                style: GoogleFonts.outfit(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),

              // Detailed metadata before / after breakdown
              if (parsedJson != null ||
                  (item.metadata != null &&
                      item.metadata!.trim().isNotEmpty)) ...[
                Container(
                  width: double.infinity,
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
                            LucideIcons.gitCompare,
                            size: 14,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Recorded Change Breakdown',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (parsedJson != null) ...[
                        if (parsedJson.containsKey('before') &&
                            parsedJson.containsKey('after')) ...[
                          Row(
                            children: [
                              Text(
                                '~~ ${parsedJson['before']} ~~',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  decoration: TextDecoration.lineThrough,
                                  color: AppColors.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(
                                LucideIcons.arrowRight,
                                size: 14,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${parsedJson['after']}',
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  color: AppColors.success,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          ...parsedJson.entries.map((e) {
                            final isOld =
                                e.key.toLowerCase().contains('old') ||
                                e.key.toLowerCase().contains('before');
                            final isNew =
                                e.key.toLowerCase().contains('new') ||
                                e.key.toLowerCase().contains('after');
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    e.key.replaceAll('_', ' '),
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    isOld ? '~~ ${e.value} ~~' : '${e.value}',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      decoration: isOld
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: isOld
                                          ? AppColors.error
                                          : (isNew
                                                ? AppColors.success
                                                : AppColors.textPrimary),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ] else ...[
                        Text(
                          item.metadata!,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.surfaceElevated,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                    side: const BorderSide(color: AppColors.border),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Close Details'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NotificationCategoryPanel extends StatelessWidget {
  final UnseenNotificationCounts? unseenCounts;
  final ValueChanged<String> onCategorySelected;

  const _NotificationCategoryPanel({
    required this.unseenCounts,
    required this.onCategorySelected,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    final categories = [
      (
        key: 'lowStock',
        title: 'Low Stock',
        subtitle: 'Inventory below minimum reorder thresholds',
        icon: LucideIcons.alertTriangle,
        color: AppColors.lowStock,
        bgColor: AppColors.lowStockBg,
        count: unseenCounts?.lowStock ?? 0,
      ),
      (
        key: 'outOfStock',
        title: 'Out of Stock',
        subtitle: 'Medicines with zero available stock',
        icon: LucideIcons.alertCircle,
        color: AppColors.outOfStock,
        bgColor: AppColors.outOfStockBg,
        count: unseenCounts?.outOfStock ?? 0,
      ),
      (
        key: 'expiringSoon',
        title: 'Expiring Soon',
        subtitle: 'Batches reaching custom alert period',
        icon: LucideIcons.clock,
        color: AppColors.expiringSoon,
        bgColor: AppColors.expiringSoonBg,
        count: unseenCounts?.expiringSoon ?? 0,
      ),
      (
        key: 'expired',
        title: 'Expired',
        subtitle: 'Batches that have reached expiry date',
        icon: LucideIcons.ban,
        color: AppColors.expired,
        bgColor: AppColors.expiredBg,
        count: unseenCounts?.expired ?? 0,
      ),
    ];

    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16) + 12),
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
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: const Icon(
                  LucideIcons.bell,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Operational Reminders',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      'Tap a category to view operational reminders',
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
          ...categories.map((cat) {
            final hasUnseen = cat.count > 0;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onCategorySelected(cat.key),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: hasUnseen
                            ? cat.color.withValues(alpha: 0.4)
                            : AppColors.border,
                        width: hasUnseen ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: cat.bgColor,
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                          ),
                          child: Icon(cat.icon, color: cat.color, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cat.title,
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                cat.subtitle,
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
                        const SizedBox(width: 8),
                        if (hasUnseen)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cat.color,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: cat.color.withValues(alpha: 0.4),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Text(
                              '${cat.count} NEW',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          )
                        else
                          Text(
                            '0',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textMuted,
                            ),
                          ),
                        const SizedBox(width: 6),
                        const Icon(
                          LucideIcons.chevronRight,
                          size: 16,
                          color: AppColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
