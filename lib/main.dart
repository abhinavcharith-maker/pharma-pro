import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/activation_config.dart';
import 'core/models/activation_models.dart';
import 'core/providers/app_providers.dart';
import 'core/routing/app_router.dart';
import 'core/services/activation_service.dart';
import 'core/services/auto_backup_service.dart';
import 'core/services/auth_service.dart';
import 'core/services/backup_export_service.dart';
import 'core/services/entitlement_storage.dart';
import 'core/services/error_recovery_service.dart';
import 'core/services/external_backup_service.dart';
import 'core/services/license_manager.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/database/app_database.dart';
import 'features/auth/app_activation_screen.dart';
import 'features/auth/app_lock_screen.dart';
import 'features/auth/welcome_page_screen.dart';
import 'features/notices/customer_notice_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorRecoveryService.initialize();

  runZonedGuarded(
    () async {
      await AutoBackupManager.initialize();

      // Pre-load Unicode fonts for PDF reports to guarantee ₹ symbol renders without missing glyphs
      try {
        await BackupExportService.getPdfTheme();
      } catch (e) {
        debugPrint('Preloading PDF fonts error: $e');
      }

      LicenseState initialLicenseState = LicenseState.notActivated;
      bool initialActivated = false;
      bool initialPasswordEnabled = false;
      bool initialOpenSellDirectly = false;
      ({String? email, String? phone}) initialRec = (email: null, phone: null);

      // Initialize database and verify first-time activation state
      AppDatabase? sharedDb;
      try {
        await AppDatabase.ensureDatabaseSeparation();
        sharedDb = AppDatabase();
        // Self-healing: roll back if prior session restore was interrupted by reboot or crash
        await BackupExportService.recoverInterruptedRestoreIfNeeded(sharedDb);
        initialLicenseState = await LicenseManager.checkLicense(sharedDb);
        initialActivated = initialLicenseState.isAccessPermitted;
        initialOpenSellDirectly = await sharedDb
            .isOpenSellMedicineDirectlyEnabled();

        final settings = await sharedDb.getSettings();
        // Ensure default interval is 5 minutes (-5) and auto backup is enabled by default
        if (settings.autoBackupIntervalHours == 1 || settings.autoBackupIntervalHours == 24) {
          await sharedDb.updateSettings(
            const StoreSettingsCompanion(
              autoBackupIntervalHours: drift.Value(-5),
              autoBackupEnabled: drift.Value(true),
            ),
          );
        }
        final activeSettings = await sharedDb.getSettings();
        if (activeSettings.autoBackupEnabled) {
          await AutoBackupManager.configureSchedule(
            enabled: true,
            intervalHours: activeSettings.autoBackupIntervalHours,
          );
        }
        initialPasswordEnabled = await sharedDb.isPasswordProtectionEnabled();
        initialRec = await sharedDb.getRecoveryInfo();
        await sharedDb.ensureGeneralMedProfilesSeeded();

        // In-app notifications remain active via database streams; native OS notifications stopped.
        await NotificationService.initialize();
      } catch (e, st) {
        debugPrint('Database initialization error: $e\n$st');
        AppDiagnosticsLogger.log(
          category: AppErrorCategory.databaseOperations,
          message: 'Database initialization error at startup: $e',
          stackTrace: st.toString(),
          context: 'main.startup',
        );
      }

      WelcomePageState initialWelcomeState = const WelcomePageState();
      try {
        if (initialLicenseState == LicenseState.activeTrial) {
          final ack = await EntitlementStorage.isTrialWelcomeAcknowledged();
          if (!ack) {
            final ent = await EntitlementStorage.getEntitlement();
            initialWelcomeState = WelcomePageState(
              type: ActivationWelcomeType.freeTrial,
              customerName: ent?.customerName,
              trialDuration: ent?.trialDuration,
              entitlement: ent,
            );
          }
        } else if (initialLicenseState == LicenseState.activePaid) {
          final rawAck =
              await EntitlementStorage.getRawPaidWelcomeAcknowledged();
          if (rawAck == 'false') {
            final ent = await EntitlementStorage.getEntitlement();
            initialWelcomeState = WelcomePageState(
              type: ActivationWelcomeType.paid,
              customerName: ent?.customerName,
              trialDuration: ent?.trialDuration,
              entitlement: ent,
            );
          }
        }
        // For existing activated users with configured store profiles, preserve completed status
        if (initialLicenseState.isAccessPermitted &&
            initialWelcomeState.type == ActivationWelcomeType.none &&
            sharedDb != null) {
          final settings = await sharedDb.getSettings();
          final hasCustomProfile =
              (settings.storeName != 'Pharma Pro Plus' &&
                  settings.storeName != 'Pharma Plus' &&
                  settings.storeName != 'PharmaPro' &&
                  settings.storeName.isNotEmpty) ||
              settings.ownerName.isNotEmpty ||
              settings.phone.isNotEmpty ||
              settings.gstNumber.isNotEmpty;
          if (hasCustomProfile) {
            await EntitlementStorage.setPharmacyOnboardingCompleted(true);
            await EntitlementStorage.setOnboardingTutorialStatus(
              OnboardingTutorialStatus.completed,
            );
          }
        }
      } catch (e) {
        debugPrint('Initial welcome state check error: $e');
      }

      // Set preferred orientations & system overlay
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);

      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarColor: Colors.white,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
      );

      ExternalBackupIntent? initialPendingBackup;
      try {
        initialPendingBackup =
            await ExternalBackupService.getInitialPendingBackup();
      } catch (e) {
        debugPrint('Initial pending backup check error: $e');
      }

      runApp(
        ProviderScope(
          overrides: [
            if (sharedDb != null) databaseProvider.overrideWithValue(sharedDb),
            licenseStateProvider.overrideWith((ref) => initialLicenseState),
            appActivatedProvider.overrideWith((ref) => initialActivated),
            welcomePageStateProvider.overrideWith((ref) => initialWelcomeState),
            passwordProtectionEnabledProvider.overrideWith(
              (ref) => initialPasswordEnabled,
            ),
            recoveryInfoProvider.overrideWith((ref) => initialRec),
            incomingBackupIntentProvider.overrideWith(
              (ref) => initialPendingBackup,
            ),
            openSellMedicineDirectlyProvider.overrideWith((ref) {
              final db = ref.watch(databaseProvider);
              return OpenSellMedicineDirectlyNotifier(
                db,
                initialOpenSellDirectly,
              );
            }),
          ],
          child: const PharmaProApp(initialChecked: true),
        ),
      );
    },
    (error, stack) {
      AppDiagnosticsLogger.log(
        category: ErrorRecoveryService.categorize(error),
        message: 'Uncaught async zone error: $error',
        stackTrace: stack.toString(),
        context: 'runZonedGuarded',
      );
    },
  );
}

class PharmaProApp extends ConsumerStatefulWidget {
  final bool initialChecked;
  const PharmaProApp({super.key, this.initialChecked = false});

  @override
  ConsumerState<PharmaProApp> createState() => _PharmaProAppState();
}

class _PharmaProAppState extends ConsumerState<PharmaProApp>
    with WidgetsBindingObserver {
  late bool _checkedSecurity;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _networkDebounceTimer;
  Timer? _diagnosticPollingTimer;
  AppLifecycleState? _lifecycleState;
  bool _isCheckingNotices = false;
  bool _hasPendingNoticeCheck = false;
  int _noticeCheckGeneration = 0;
  DateTime? _lastNoticeCheckTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkedSecurity = widget.initialChecked;
    if (!_checkedSecurity) {
      _initSecurity();
    }
    _triggerStartupSync();
    _startRuntimeExpirationWatcher();
    LicenseManager.startPeriodicSync();
    _initConnectivityAndNotices();
    ExternalBackupService.pendingBackupNotifier.addListener(
      _onPendingBackupChanged,
    );
    ExternalBackupService.initialize();
  }

  void _onPendingBackupChanged() {
    if (mounted) {
      ref.read(incomingBackupIntentProvider.notifier).state =
          ExternalBackupService.pendingBackupNotifier.value;
    }
  }

  void _initConnectivityAndNotices() {
    // Event-driven network interface listener via connectivity_plus (Problem 3 & 4)
    try {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
        results,
      ) {
        _handleConnectivityChanged(results);
      });
    } catch (e) {
      debugPrint('Connectivity listener setup notice: $e');
    }

    // TEMPORARY 1-MINUTE DIAGNOSTIC MODE: Fallback Periodic Scheduler
    // Initialized exactly once; checks Zeronnn Customer Notice API every 1 minute while active.
    _startDiagnosticPollingTimer();

    // Initial startup check after post-frame rendering
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkConnectionAndNotices(trigger: 'startup');
    });
  }

  void _startDiagnosticPollingTimer() {
    _diagnosticPollingTimer?.cancel();
    _diagnosticPollingTimer = Timer.periodic(
      ActivationConfig.customerNoticeDiagnosticInterval,
      (_) {
        if (!mounted) return;
        if (_lifecycleState == null ||
            _lifecycleState == AppLifecycleState.resumed) {
          _checkConnectionAndNotices(trigger: 'periodic_1min');
        }
      },
    );
  }

  void _handleConnectivityChanged(List<ConnectivityResult> results) {
    final isCompletelyOffline =
        results.isEmpty || results.every((r) => r == ConnectivityResult.none);
    if (isCompletelyOffline) {
      _networkDebounceTimer?.cancel();
      if (mounted) {
        ref.read(zeronnnConnectionStatusProvider.notifier).state = false;
      }
      return;
    }

    // Network interface became available (Wi-Fi, Cellular, etc.)
    // Debounce slightly to allow DHCP and connection negotiation to settle, then verify authoritatively
    _networkDebounceTimer?.cancel();
    _networkDebounceTimer = Timer(const Duration(milliseconds: 600), () {
      _checkConnectionAndNotices(trigger: 'network_transition');
    });
  }

  /// Single-flight authoritative notice check that also determines Zeronnn reachability.
  /// Guarantees:
  /// 1. Coalesces concurrent events into a single follow-up check (Problem 6)
  /// 2. Generation token prevents out-of-order race conditions from overwriting state (Problem 6)
  /// 3. Sets zeronnnConnectionStatusProvider to true (GREEN) on HTTP 200, false (RED) on failure (Problem 2 & 5)
  /// 4. Does NOT clear existing queued notices on transient network failure (Problem 7)
  Future<void> _checkConnectionAndNotices({
    String trigger = 'unspecified',
  }) async {
    if (!mounted) return;

    if (_isCheckingNotices) {
      _hasPendingNoticeCheck = true;
      return;
    }

    _isCheckingNotices = true;
    final currentGen = ++_noticeCheckGeneration;

    try {
      final db = ref.read(databaseProvider);
      final result = await CustomerNoticeService.checkNoticesAndReachability(
        db: db,
        trigger: trigger,
      );

      if (!mounted) return;

      // Only the latest generation updates state to eliminate false red/green flicker (Problem 6)
      if (currentGen == _noticeCheckGeneration) {
        // Authoritative Zeronnn reachability updates the connection indicator (Problem 5)
        ref.read(zeronnnConnectionStatusProvider.notifier).state =
            result.isReachable;

        if (result.isReachable) {
          _lastNoticeCheckTime = DateTime.now();

          // Enqueue new unacknowledged notices (Problem 7)
          if (result.notices.isNotEmpty) {
            ref
                .read(customerNoticeQueueProvider.notifier)
                .setNotices(result.notices);
            debugPrint('[ZERONNN NOTICE] Queue size: ${result.notices.length}');
            debugPrint(
              '[ZERONNN NOTICE] Active notice set: ${result.notices.first.noticeId}',
            );
            debugPrint('[ZERONNN NOTICE] CustomerNoticeScreen should present');
          }
          unawaited(CustomerNoticeService.syncPendingAcknowledgements(db: db));
          unawaited(LicenseManager.syncEntitlement());
        }
        // NOTE: If result.isReachable is false, we DO NOT clear customerNoticeQueueProvider (Problem 7)
      }
    } catch (e) {
      debugPrint('Connection & notice sync error: $e');
      if (mounted && currentGen == _noticeCheckGeneration) {
        ref.read(zeronnnConnectionStatusProvider.notifier).state = false;
      }
    } finally {
      _isCheckingNotices = false;
      if (_hasPendingNoticeCheck && mounted) {
        _hasPendingNoticeCheck = false;
        _checkConnectionAndNotices(trigger: 'coalesced_pending');
      }
    }
  }

  void _startRuntimeExpirationWatcher() {
    final currentLic = ref.read(licenseStateProvider);
    if (currentLic.isAccessPermitted) {
      LicenseManager.startRuntimeWatcher(
        onStateChanged: (newState) {
          if (mounted) {
            ref.read(licenseStateProvider.notifier).state = newState;
            ref.read(appActivatedProvider.notifier).state =
                newState.isAccessPermitted;
          }
        },
        db: ref.read(databaseProvider),
      );
    } else {
      LicenseManager.stopRuntimeWatcher();
    }
  }

  @override
  void dispose() {
    _diagnosticPollingTimer?.cancel();
    _diagnosticPollingTimer = null;
    _networkDebounceTimer?.cancel();
    _connectivitySubscription?.cancel();
    LicenseManager.stopRuntimeWatcher();
    LicenseManager.stopPeriodicSync();
    ExternalBackupService.pendingBackupNotifier.removeListener(
      _onPendingBackupChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      _checkLicenseAndSync();
      ExternalBackupService.checkPendingBackup();
      unawaited(
        NotificationService.checkAndTriggerExpiryNotifications(
          ref.read(databaseProvider),
        ),
      );
      final now = DateTime.now();
      final isCurrentlyOnline = ref.read(zeronnnConnectionStatusProvider);
      // Resume is throttled: at least 25s since last successful check, or if currently offline (Problem 3 & Case 6)
      if (_lastNoticeCheckTime == null ||
          now.difference(_lastNoticeCheckTime!) > const Duration(seconds: 25) ||
          !isCurrentlyOnline) {
        _checkConnectionAndNotices(trigger: 'app_resumed');
      }
    }
  }

  Future<void> _checkLicenseAndSync() async {
    try {
      final db = ref.read(databaseProvider);
      final licState = await LicenseManager.checkLicense(db);
      ref.read(licenseStateProvider.notifier).state = licState;
      ref.read(appActivatedProvider.notifier).state =
          licState.isAccessPermitted;

      if (licState.isAccessPermitted) {
        _startRuntimeExpirationWatcher();
      } else {
        LicenseManager.stopRuntimeWatcher();
      }

      // Entitlement synchronization if connected
      final online = await ActivationService.checkInternetConnectivity();
      if (online) {
        final syncRes = await LicenseManager.syncEntitlement();
        if (syncRes.success) {
          final updated = await LicenseManager.checkLicense(db);
          ref.read(licenseStateProvider.notifier).state = updated;
          ref.read(appActivatedProvider.notifier).state =
              updated.isAccessPermitted;
          if (updated.isAccessPermitted) {
            _startRuntimeExpirationWatcher();
          } else {
            LicenseManager.stopRuntimeWatcher();
          }
        }
      }
    } catch (_) {}
  }

  void _triggerStartupSync() {
    // Non-blocking background sync on launch
    Future.microtask(() async {
      try {
        final online = await ActivationService.checkInternetConnectivity();
        if (online) {
          final syncRes = await LicenseManager.syncEntitlement();
          if (syncRes.success && mounted) {
            final db = ref.read(databaseProvider);
            final updated = await LicenseManager.checkLicense(db);
            ref.read(licenseStateProvider.notifier).state = updated;
            ref.read(appActivatedProvider.notifier).state =
                updated.isAccessPermitted;
            if (updated.isAccessPermitted) {
              _startRuntimeExpirationWatcher();
            } else {
              LicenseManager.stopRuntimeWatcher();
            }
          }
        }
      } catch (_) {}
    });
  }

  Future<void> _initSecurity() async {
    try {
      final db = ref.read(databaseProvider);
      final licState = await LicenseManager.checkLicense(db);
      final isActivated = licState.isAccessPermitted;
      final enabled = await db.isPasswordProtectionEnabled();
      final rec = await db.getRecoveryInfo();
      ref.read(licenseStateProvider.notifier).state = licState;
      ref.read(appActivatedProvider.notifier).state = isActivated;
      ref.read(passwordProtectionEnabledProvider.notifier).state = enabled;
      ref.read(recoveryInfoProvider.notifier).state = rec;

      // Check if welcome page acknowledgment is pending
      if (licState == LicenseState.activeTrial) {
        final ack = await EntitlementStorage.isTrialWelcomeAcknowledged();
        if (!ack) {
          final ent = await EntitlementStorage.getEntitlement();
          ref.read(welcomePageStateProvider.notifier).state = WelcomePageState(
            type: ActivationWelcomeType.freeTrial,
            customerName: ent?.customerName,
            trialDuration: ent?.trialDuration,
            entitlement: ent,
          );
        }
      } else if (licState == LicenseState.activePaid) {
        final rawAck = await EntitlementStorage.getRawPaidWelcomeAcknowledged();
        if (rawAck == 'false') {
          final ent = await EntitlementStorage.getEntitlement();
          ref.read(welcomePageStateProvider.notifier).state = WelcomePageState(
            type: ActivationWelcomeType.paid,
            customerName: ent?.customerName,
            trialDuration: ent?.trialDuration,
            entitlement: ent,
          );
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _checkedSecurity = true);
      _checkConnectionAndNotices(trigger: 'security_initialized');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<LicenseState>(licenseStateProvider, (previous, next) {
      if (next.isAccessPermitted) {
        _startRuntimeExpirationWatcher();
      } else {
        LicenseManager.stopRuntimeWatcher();
      }
      // When app transitions from non-activated -> activated, trigger notice check (Problem 1)
      if (next.isAccessPermitted &&
          (previous == null || !previous.isAccessPermitted)) {
        _checkConnectionAndNotices(trigger: 'license_activated');
      }
    });

    // When welcome page is acknowledged/dismissed, customer identity is active (Problem 1)
    ref.listen<WelcomePageState>(welcomePageStateProvider, (previous, next) {
      if (previous?.isVisible == true && !next.isVisible) {
        _checkConnectionAndNotices(trigger: 'welcome_acknowledged');
      }
    });

    final licenseState = ref.watch(licenseStateProvider);
    final isActivated = licenseState.isAccessPermitted;
    final isProtected = ref.watch(passwordProtectionEnabledProvider);
    final isUnlocked = ref.watch(authUnlockedProvider);
    final welcomeState = ref.watch(welcomePageStateProvider);
    final activeNotice = ref.watch(activeCustomerNoticeProvider);

    final pendingBackupIntent = ref.watch(incomingBackupIntentProvider);
    final hasPendingBackup = pendingBackupIntent != null;

    final showWelcome = welcomeState.isVisible && !hasPendingBackup;
    final showLock =
        _checkedSecurity &&
        isActivated &&
        isProtected &&
        !isUnlocked &&
        !showWelcome &&
        !hasPendingBackup;
    final showNotice =
        _checkedSecurity &&
        !showWelcome &&
        !showLock &&
        activeNotice != null &&
        !hasPendingBackup;
    final showActivation =
        _checkedSecurity &&
        !isActivated &&
        !showWelcome &&
        !showNotice &&
        !hasPendingBackup;

    return MaterialApp.router(
      title: 'PharmaPro Plus',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      routerConfig: appRouter,
      builder: (context, child) {
        return AppErrorBoundary(
          child: Stack(
            children: [
              if (child != null)
                AbsorbPointer(
                  absorbing:
                      showWelcome || showLock || showNotice || showActivation,
                  child: child,
                ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (widget, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.0, -0.02),
                        end: Offset.zero,
                      ).animate(animation),
                      child: widget,
                    ),
                  );
                },
                child: showWelcome
                    ? Navigator(
                        key: const ValueKey('welcome_page_overlay'),
                        onGenerateRoute: (settings) => MaterialPageRoute(
                          builder: (context) =>
                              WelcomePageScreen(welcomeState: welcomeState),
                        ),
                      )
                    : showLock
                    ? Navigator(
                        key: const ValueKey('app_lock_overlay'),
                        onGenerateRoute: (settings) => MaterialPageRoute(
                          builder: (context) => const AppLockScreen(),
                        ),
                      )
                    : showNotice
                    ? Navigator(
                        key: ValueKey(
                          'customer_notice_${activeNotice.noticeId}',
                        ),
                        onGenerateRoute: (settings) => MaterialPageRoute(
                          builder: (context) =>
                              CustomerNoticeScreen(notice: activeNotice),
                        ),
                      )
                    : showActivation
                    ? Navigator(
                        key: const ValueKey('app_activation_overlay'),
                        onGenerateRoute: (settings) => MaterialPageRoute(
                          builder: (context) => const AppActivationScreen(),
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('unlocked_empty')),
              ),
            ],
          ),
        );
      },
    );
  }
}
