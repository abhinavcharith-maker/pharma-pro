import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/onboarding_tutorial_service.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_screen.dart';
import '../reports/reports_screen.dart';
import '../sell_medicine/sell_medicine_screen.dart';
import '../stock_management/stock_management_screen.dart';
import '../suppliers/supplier_management_screen.dart';

/// Lightweight wrapper to preserve page state and avoid rebuilding screens during swipes (§20)
class KeepAliveWrapper extends StatefulWidget {
  final Widget child;
  const KeepAliveWrapper({super.key, required this.child});

  @override
  State<KeepAliveWrapper> createState() => _KeepAliveWrapperState();
}

class _KeepAliveWrapperState extends State<KeepAliveWrapper>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Primary mobile section container with smooth horizontal swipe navigation (§20)
class MainSwipeNavigationScreen extends ConsumerStatefulWidget {
  final int initialPage;

  const MainSwipeNavigationScreen({super.key, this.initialPage = 0});

  @override
  ConsumerState<MainSwipeNavigationScreen> createState() =>
      _MainSwipeNavigationScreenState();
}

class _MainSwipeNavigationScreenState
    extends ConsumerState<MainSwipeNavigationScreen>
    with TickerProviderStateMixin {
  late final PageController _pageController;
  late int _currentPage;
  late final AnimationController _directTransitionController;
  bool _isDirectNavigating = false;
  StateController<PageController?>? _pageControllerNotifier;

  @override
  void initState() {
    super.initState();
    final directSell = ref.read(openSellMedicineDirectlyProvider);
    final effectiveInitial = (widget.initialPage == 0 && directSell)
        ? 1
        : widget.initialPage;
    _currentPage = effectiveInitial.clamp(0, 4);
    _pageController = PageController(initialPage: _currentPage);
    _directTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        _pageControllerNotifier = ref.read(
          primaryPageControllerProvider.notifier,
        );
        _pageControllerNotifier?.state = _pageController;
        ref.read(primaryNavIndexProvider.notifier).state = _currentPage;
        if (_currentPage == 1) {
          ref.read(sellSearchFocusTriggerProvider.notifier).state++;
        }
        final isPermitted = ref.read(licenseStateProvider).isAccessPermitted;
        if (isPermitted && mounted) {
          await OnboardingTutorialService.startTutorialIfEligible(
            ref,
            ref.read(databaseProvider),
          );
        }
      }
    });
  }

  @override
  void didUpdateWidget(MainSwipeNavigationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialPage != widget.initialPage) {
      final target = widget.initialPage.clamp(0, 4);
      if (_currentPage != target && _pageController.hasClients) {
        _performDirectTransition(target);
      }
    }
  }

  @override
  void dispose() {
    final notifier = _pageControllerNotifier;
    final controller = _pageController;
    if (notifier != null) {
      Future.microtask(() {
        try {
          if (notifier.mounted && notifier.state == controller) {
            notifier.state = null;
          }
        } catch (_) {}
      });
    }
    _directTransitionController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _performDirectTransition(int targetIndex) async {
    if (!_pageController.hasClients ||
        _currentPage == targetIndex ||
        _isDirectNavigating) {
      return;
    }

    _isDirectNavigating = true;
    try {
      // 1. Subtle fade out of current page (70ms)
      await _directTransitionController.forward();
      if (!mounted || !_pageController.hasClients) return;

      // 2. Direct instantaneous jump to target page without intermediate sliding (§1)
      _pageController.jumpToPage(targetIndex);
      if (mounted) {
        setState(() => _currentPage = targetIndex);
        ref.read(primaryNavIndexProvider.notifier).state = targetIndex;
      }

      if (targetIndex == 1) {
        ref.read(sellSearchFocusTriggerProvider.notifier).state++;
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }

      // 3. Subtle fade in of new page (110ms)
      if (mounted) {
        await _directTransitionController.reverse();
      }
    } finally {
      _isDirectNavigating = false;
    }
  }

  void _onPageChanged(int index) {
    if (_isDirectNavigating) return;

    setState(() => _currentPage = index);
    ref.read(primaryNavIndexProvider.notifier).state = index;

    if (index == 1) {
      // Swiping into Sell Medicine: trigger auto-focus on search field (§5)
      ref.read(sellSearchFocusTriggerProvider.notifier).state++;
    } else {
      // Dismiss any active keyboard when swiping away to other screens (§20)
      FocusManager.instance.primaryFocus?.unfocus();
    }

    // Subtle tactile tick on page snap
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    // Listen for direct click navigation requests (§1)
    ref.listen<int?>(directNavRequestProvider, (previous, next) {
      if (next != null) {
        _performDirectTransition(next);
        ref.read(directNavRequestProvider.notifier).state = null;
      }
    });

    return PopScope(
      canPop: _currentPage == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _currentPage > 0) {
          // Return to dashboard first on Android system back via clean direct transition
          _performDirectTransition(0);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Stack(
          children: [
            // -----------------------------------------------------------
            // PRIMARY 5 SECTIONS PAGE VIEW (§20)
            // Interactive finger swipe preserved; click navigation uses direct transition (§1)
            // -----------------------------------------------------------
            FadeTransition(
              opacity: Tween<double>(begin: 1.0, end: 0.0).animate(
                CurvedAnimation(
                  parent: _directTransitionController,
                  curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
                  reverseCurve: const Interval(
                    0.0,
                    1.0,
                    curve: Curves.easeOutCubic,
                  ),
                ),
              ),
              child: SlideTransition(
                position:
                    Tween<Offset>(
                      begin: Offset.zero,
                      end: const Offset(0.0, 0.015),
                    ).animate(
                      CurvedAnimation(
                        parent: _directTransitionController,
                        curve: Curves.easeOutCubic,
                        reverseCurve: Curves.easeOutCubic,
                      ),
                    ),
                child: PageView(
                  controller: _pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: _onPageChanged,
                  children: const [
                    // 0. Dashboard
                    KeepAliveWrapper(child: DashboardScreen()),
                    // 1. Sell Medicines
                    KeepAliveWrapper(child: SellMedicineScreen()),
                    // 2. Stock Management
                    KeepAliveWrapper(child: StockManagementScreen()),
                    // 3. Supplier Management
                    KeepAliveWrapper(child: SupplierManagementScreen()),
                    // 4. Reports and Backup
                    KeepAliveWrapper(child: ReportsScreen()),
                  ],
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }
}
