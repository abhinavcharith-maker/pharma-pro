import 'package:flutter/material.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../database/app_database.dart';
import '../models/activation_models.dart';
import 'entitlement_storage.dart';

/// Steps in the interactive onboarding tutorial workflow
enum OnboardingTutorialStep {
  none,
  settingsButton, // Step 1: Spotlight Settings icon in dashboard header
  pharmacyForm, // Step 2: Spotlight Pharmacy Information section in Settings
  saveButton, // Step 3: Spotlight Save button
  backButton, // Step 4: Spotlight Back button to return to dashboard
}

/// Persistent and debug keys for target UI widgets during tutorial
class OnboardingTutorialKeys {
  static final GlobalKey settingsButtonKey = GlobalKey(
    debugLabel: 'onboarding_settings_btn',
  );
  static final GlobalKey pharmacySectionKey = GlobalKey(
    debugLabel: 'onboarding_pharmacy_section',
  );
  static final GlobalKey saveButtonKey = GlobalKey(
    debugLabel: 'onboarding_save_btn',
  );
  static final GlobalKey settingsBackButtonKey = GlobalKey(
    debugLabel: 'onboarding_back_btn',
  );
}

/// Active tutorial step provider
final onboardingTutorialStepProvider = StateProvider<OnboardingTutorialStep>(
  (ref) => OnboardingTutorialStep.none,
);

/// Manager for interactive onboarding tutorial lifecycle and persistence.
/// Guarantees the tutorial runs ONLY on genuinely fresh install / reinstall.
class OnboardingTutorialService {
  static const String kvTutorialShownOnce = 'onboarding_tutorial_shown_once_v1';

  static Future<void> markShownOnce(AppDatabase? db) async {
    if (db == null) return;
    try {
      await db.setKeyValue(kvTutorialShownOnce, 'true');
    } catch (_) {}
  }

  /// Checks whether the user is eligible for the guided interactive tutorial.
  /// Returns `true` ONLY on first install / reinstall (never on renewals,
  /// subscription expiry warnings, internet reconnects, or upgrades).
  static Future<bool> isEligible(AppDatabase db) async {
    final status = await EntitlementStorage.getOnboardingTutorialStatus();
    if (status == OnboardingTutorialStatus.completed ||
        status == OnboardingTutorialStatus.skipped) {
      await markShownOnce(db);
      return false;
    }

    try {
      if ((await db.getKeyValue(kvTutorialShownOnce)) == 'true') {
        return false;
      }
    } catch (_) {}

    if (await EntitlementStorage.isPharmacyOnboardingCompleted()) {
      await EntitlementStorage.setOnboardingTutorialStatus(
        OnboardingTutorialStatus.completed,
      );
      await markShownOnce(db);
      return false;
    }

    try {
      final settings = await db.getSettings();
      // If store profile was already customized or operational records exist,
      // this is not a fresh install — never interrupt with tutorials.
      final hasCustomProfile = (settings.storeName != 'Pharma Pro Plus' &&
              settings.storeName != 'Pharma Plus' &&
              settings.storeName != 'PharmaPro' &&
              settings.storeName.trim().isNotEmpty) ||
          settings.ownerName.trim().isNotEmpty ||
          settings.phone.trim().isNotEmpty ||
          settings.email.trim().isNotEmpty ||
          settings.address.trim().isNotEmpty ||
          settings.gstNumber.trim().isNotEmpty ||
          (settings.drugLicenseNumber ?? '').trim().isNotEmpty;

      if (hasCustomProfile) {
        await EntitlementStorage.setOnboardingTutorialStatus(
          OnboardingTutorialStatus.completed,
        );
        await EntitlementStorage.setPharmacyOnboardingCompleted(true);
        await markShownOnce(db);
        return false;
      }

      final activityRow = await db.customSelect('''
        SELECT
          (SELECT COUNT(*) FROM sales) +
          (SELECT COUNT(*) FROM purchases) +
          (SELECT COUNT(*) FROM batches) AS c;
      ''').getSingle();
      if (activityRow.read<int>('c') > 0) {
        await EntitlementStorage.setOnboardingTutorialStatus(
          OnboardingTutorialStatus.completed,
        );
        await EntitlementStorage.setPharmacyOnboardingCompleted(true);
        await markShownOnce(db);
        return false;
      }
    } catch (_) {}

    if (status == OnboardingTutorialStatus.inProgress) {
      return false;
    }

    return true;
  }

  /// Starts the tutorial ONLY if eligible for initial install/reinstall,
  /// and atomically marks [kvTutorialShownOnce] so connectivity/expiry
  /// rebuilds cannot trigger it a second time.
  static Future<bool> startTutorialIfEligible(
    dynamic ref,
    AppDatabase? db,
  ) async {
    if (ref.read(onboardingTutorialStepProvider) !=
        OnboardingTutorialStep.none) {
      return false;
    }
    if (db != null) {
      final eligible = await isEligible(db);
      if (!eligible) return false;
      await markShownOnce(db);
    }
    await startTutorial(ref, db: db);
    return true;
  }

  /// Initiates the onboarding tutorial starting at Step 1 (Settings button)
  static Future<void> startTutorial(dynamic ref, {AppDatabase? db}) async {
    await markShownOnce(db);
    await EntitlementStorage.setOnboardingTutorialStatus(
      OnboardingTutorialStatus.inProgress,
    );
    ref.read(onboardingTutorialStepProvider.notifier).state =
        OnboardingTutorialStep.settingsButton;
  }

  /// Advances the tutorial to a specific step
  static void advanceToStep(dynamic ref, OnboardingTutorialStep step) {
    ref.read(onboardingTutorialStepProvider.notifier).state = step;
  }

  /// Marks the tutorial as completed and restores normal interaction
  static Future<void> completeTutorial(dynamic ref, {AppDatabase? db}) async {
    await markShownOnce(db);
    await EntitlementStorage.setOnboardingTutorialStatus(
      OnboardingTutorialStatus.completed,
    );
    await EntitlementStorage.setPharmacyOnboardingCompleted(true);
    ref.read(onboardingTutorialStepProvider.notifier).state =
        OnboardingTutorialStep.none;
  }

  /// User skipped the tutorial
  static Future<void> skipTutorial(dynamic ref, {AppDatabase? db}) async {
    await markShownOnce(db);
    await EntitlementStorage.setOnboardingTutorialStatus(
      OnboardingTutorialStatus.skipped,
    );
    await EntitlementStorage.setPharmacyOnboardingCompleted(true);
    ref.read(onboardingTutorialStepProvider.notifier).state =
        OnboardingTutorialStep.none;
  }
}
