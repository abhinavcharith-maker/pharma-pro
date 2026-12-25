/// High-level license status determined by centralized LicenseManager.
enum LicenseState {
  activePaid,
  activeTrial,
  expiredTrial,
  expiredSubscription,
  locked,
  invalid,
  notActivated,
  rebootVerificationRequired,
}

extension LicenseStateX on LicenseState {
  String toDisplayString() {
    switch (this) {
      case LicenseState.activePaid:
        return 'Active (Paid)';
      case LicenseState.activeTrial:
        return 'Active (Free Trial)';
      case LicenseState.expiredTrial:
        return 'Trial Expired';
      case LicenseState.expiredSubscription:
        return 'Subscription Expired';
      case LicenseState.locked:
        return 'Installation Locked';
      case LicenseState.invalid:
        return 'Invalid Entitlement';
      case LicenseState.notActivated:
        return 'Not Activated';
      case LicenseState.rebootVerificationRequired:
        return 'Reboot Verification Required';
    }
  }

  bool get isAccessPermitted =>
      this == LicenseState.activePaid || this == LicenseState.activeTrial;
}

/// Lifecycle states for the step-by-step interactive onboarding tutorial
enum OnboardingTutorialStatus {
  notStarted,
  inProgress,
  completed,
  skipped,
}

/// Server-issued cryptographically bound entitlement payload.
class Entitlement {
  final String customerId;
  final String? customerName;
  final String accountType; // 'FREE_TRIAL', 'PAID'
  final String? planType; // 'PERMANENTLY_PAID', 'FREE_TRIAL', 'YEARLY_SUBSCRIPTION', 'MONTHLY_SUBSCRIPTION'
  final bool isPermanent;
  final String status; // 'TRIAL_ACTIVE', 'ACTIVE', 'EXPIRED', 'DEACTIVATED'
  final String?
  trialDuration; // '5_MINUTES', '30_MINUTES', '1_HOUR', '7_DAYS', '14_DAYS'
  final String? trialStartedAt;
  final String? trialExpiresAt;
  final int? subscriptionDurationMonths;
  final String? subscriptionStartedAt;
  final String? subscriptionExpiresAt;
  final String? activatedAt;
  final String? apiKeyAccessType; // 'LIMITED' | 'UNLIMITED'
  final int? apiMonthlyLimit; // 4 for Limited, 20 for Unlimited, or custom positive limit
  final bool? isUnlimitedApiAccess;
  final String installationId;
  final String entitlementId;
  final String issuedAt;
  final String appName;
  final String signature;

  const Entitlement({
    required this.customerId,
    this.customerName,
    required this.accountType,
    this.planType,
    this.isPermanent = false,
    required this.status,
    this.trialDuration,
    this.trialStartedAt,
    this.trialExpiresAt,
    this.subscriptionDurationMonths,
    this.subscriptionStartedAt,
    this.subscriptionExpiresAt,
    this.activatedAt,
    this.apiKeyAccessType,
    this.apiMonthlyLimit,
    this.isUnlimitedApiAccess,
    required this.installationId,
    required this.entitlementId,
    required this.issuedAt,
    required this.appName,
    required this.signature,
  });

  bool get isUnlimitedAiApi =>
      isUnlimitedApiAccess == true ||
      apiKeyAccessType?.trim().toUpperCase() == 'UNLIMITED';

  int get effectiveAiMonthlyLimit {
    final limit = apiMonthlyLimit;
    if (limit != null && limit >= 1) return limit;
    return isUnlimitedAiApi ? 20 : 4;
  }

  String get aiApiAccessDisplayLabel => isUnlimitedAiApi
      ? 'Unlimited ($effectiveAiMonthlyLimit / month)'
      : 'Limited ($effectiveAiMonthlyLimit / month)';

  Entitlement copyWithApiKeyAccess({
    String? apiKeyAccessType,
    int? apiMonthlyLimit,
    bool? isUnlimitedApiAccess,
  }) {
    return Entitlement(
      customerId: customerId,
      customerName: customerName,
      accountType: accountType,
      planType: planType,
      isPermanent: isPermanent,
      status: status,
      trialDuration: trialDuration,
      trialStartedAt: trialStartedAt,
      trialExpiresAt: trialExpiresAt,
      subscriptionDurationMonths: subscriptionDurationMonths,
      subscriptionStartedAt: subscriptionStartedAt,
      subscriptionExpiresAt: subscriptionExpiresAt,
      activatedAt: activatedAt,
      apiKeyAccessType: apiKeyAccessType ?? this.apiKeyAccessType,
      apiMonthlyLimit: apiMonthlyLimit ?? this.apiMonthlyLimit,
      isUnlimitedApiAccess: isUnlimitedApiAccess ?? this.isUnlimitedApiAccess,
      installationId: installationId,
      entitlementId: entitlementId,
      issuedAt: issuedAt,
      appName: appName,
      signature: signature,
    );
  }

  bool get isPaid =>
      accountType.toUpperCase() == 'PAID' ||
      planType == 'PERMANENTLY_PAID' ||
      planType == 'YEARLY_SUBSCRIPTION' ||
      planType == 'MONTHLY_SUBSCRIPTION';

  bool get isFreeTrial =>
      accountType.toUpperCase() == 'FREE_TRIAL' || planType == 'FREE_TRIAL';

  bool get isPermanentlyPaid =>
      isPermanent == true ||
      planType == 'PERMANENTLY_PAID' ||
      (isPaid &&
          subscriptionExpiresAt == null &&
          subscriptionDurationMonths == null &&
          planType != 'YEARLY_SUBSCRIPTION' &&
          planType != 'MONTHLY_SUBSCRIPTION');

  bool get isYearlySubscription => planType == 'YEARLY_SUBSCRIPTION';

  bool get isMonthlySubscription => planType == 'MONTHLY_SUBSCRIPTION';

  bool get isSubscription =>
      isYearlySubscription ||
      isMonthlySubscription ||
      (isPaid && !isPermanentlyPaid);

  DateTime? get trialStartDateTime =>
      trialStartedAt != null ? DateTime.tryParse(trialStartedAt!) : null;

  DateTime? get trialExpiresDateTime =>
      trialExpiresAt != null ? DateTime.tryParse(trialExpiresAt!) : null;

  DateTime? get subscriptionStartDateTime => subscriptionStartedAt != null
      ? DateTime.tryParse(subscriptionStartedAt!)
      : null;

  DateTime? get subscriptionExpiresDateTime => subscriptionExpiresAt != null
      ? DateTime.tryParse(subscriptionExpiresAt!)
      : null;

  DateTime? get activatedDateTime =>
      activatedAt != null ? DateTime.tryParse(activatedAt!) : null;

  String get displayPlanName {
    if (isPermanentlyPaid) {
      return 'Permanent Access';
    }
    if (isYearlySubscription) {
      return 'Yearly Subscription';
    }
    if (isMonthlySubscription) {
      final months = subscriptionDurationMonths ?? 1;
      return '$months-Month Subscription';
    }
    if (isFreeTrial) {
      return 'Free Trial';
    }
    return isPaid ? 'Full License' : 'Unactivated';
  }

  static bool isCalendarDateOnly(String? raw) {
    if (raw == null) return false;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) return true;
    final dt = DateTime.tryParse(trimmed);
    if (dt == null) return false;
    if (dt.hour == 0 &&
        dt.minute == 0 &&
        dt.second == 0 &&
        dt.millisecond == 0) {
      return true;
    }
    return false;
  }

  static DateTime? resolveEffectiveExpiryInstant(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final dt = DateTime.tryParse(raw.trim());
    if (dt == null) return null;
    if (isCalendarDateOnly(raw)) {
      // In Asia/Kolkata (UTC + 5:30), determine the calendar date
      const istOffset = Duration(hours: 5, minutes: 30);
      final kolkataTime = dt.isUtc ? dt.add(istOffset) : dt;
      // Valid throughout that entire calendar day until start of next day in Kolkata:
      final nextDayKolkata = DateTime.utc(
        kolkataTime.year,
        kolkataTime.month,
        kolkataTime.day + 1,
      );
      final nextDayUtc = nextDayKolkata.subtract(istOffset);
      return nextDayUtc;
    }
    return dt.toUtc();
  }

  DateTime? get subscriptionEffectiveExpiryUtc =>
      resolveEffectiveExpiryInstant(subscriptionExpiresAt);

  DateTime? get trialEffectiveExpiryUtc =>
      resolveEffectiveExpiryInstant(trialExpiresAt);

  bool isTrialExpired(DateTime currentValidTime) {
    if (isPaid) return false;
    final expUtc = trialEffectiveExpiryUtc;
    if (expUtc == null) return false;
    final currUtc = currentValidTime.toUtc();
    return currUtc.isAfter(expUtc) || currUtc.isAtSameMomentAs(expUtc);
  }

  bool isSubscriptionExpired(DateTime currentValidTime) {
    if (isPermanentlyPaid || !isPaid) return false;
    final expUtc = subscriptionEffectiveExpiryUtc;
    if (expUtc == null) return false;
    final currUtc = currentValidTime.toUtc();
    return currUtc.isAfter(expUtc) || currUtc.isAtSameMomentAs(expUtc);
  }

  Map<String, dynamic> toJson() => {
    'customerId': customerId,
    if (customerName != null) 'customerName': customerName,
    'accountType': accountType,
    if (planType != null) 'planType': planType,
    'isPermanent': isPermanent,
    'status': status,
    if (trialDuration != null) 'trialDuration': trialDuration,
    if (trialStartedAt != null) 'trialStartedAt': trialStartedAt,
    if (trialExpiresAt != null) 'trialExpiresAt': trialExpiresAt,
    if (subscriptionDurationMonths != null)
      'subscriptionDurationMonths': subscriptionDurationMonths,
    if (subscriptionStartedAt != null)
      'subscriptionStartedAt': subscriptionStartedAt,
    if (subscriptionExpiresAt != null)
      'subscriptionExpiresAt': subscriptionExpiresAt,
    if (activatedAt != null) 'activatedAt': activatedAt,
    if (apiKeyAccessType != null) 'apiKeyAccessType': apiKeyAccessType,
    if (apiMonthlyLimit != null) 'apiMonthlyLimit': apiMonthlyLimit,
    if (isUnlimitedApiAccess != null) 'isUnlimitedApiAccess': isUnlimitedApiAccess,
    'installationId': installationId,
    'entitlementId': entitlementId,
    'issuedAt': issuedAt,
    'appName': appName,
    'signature': signature,
  };

  factory Entitlement.fromJson(Map<String, dynamic> json) {
    final rawAccountType =
        json['accountType']?.toString().toUpperCase() ?? 'FREE_TRIAL';
    final rawPlanType = json['planType']?.toString().toUpperCase();
    final isPerm =
        json['isPermanent'] == true ||
        json['isPermanent'] == 1 ||
        json['isPermanent'] == '1' ||
        json['isPermanent'] == 'true' ||
        rawPlanType == 'PERMANENTLY_PAID';

    final rawApiType = json['apiKeyAccessType']?.toString().trim().toUpperCase();
    final rawUnlimited = json['isUnlimitedApiAccess'];
    final bool? parsedUnlimited = rawUnlimited == null
        ? (rawApiType != null ? rawApiType == 'UNLIMITED' : null)
        : (rawUnlimited == true ||
              rawUnlimited == 1 ||
              rawUnlimited == '1' ||
              rawUnlimited == 'true');
    final parsedApiLimit = json['apiMonthlyLimit'] is int
        ? json['apiMonthlyLimit'] as int
        : int.tryParse(json['apiMonthlyLimit']?.toString() ?? '');

    return Entitlement(
      customerId: json['customerId']?.toString() ?? '',
      customerName: json['customerName']?.toString(),
      accountType: rawAccountType,
      planType: rawPlanType,
      isPermanent: isPerm,
      status: json['status']?.toString().toUpperCase() ?? 'ACTIVE',
      trialDuration: json['trialDuration']?.toString(),
      trialStartedAt: json['trialStartedAt']?.toString(),
      trialExpiresAt: json['trialExpiresAt']?.toString(),
      subscriptionDurationMonths: json['subscriptionDurationMonths'] is int
          ? json['subscriptionDurationMonths'] as int
          : int.tryParse(json['subscriptionDurationMonths']?.toString() ?? ''),
      subscriptionStartedAt: json['subscriptionStartedAt']?.toString(),
      subscriptionExpiresAt: json['subscriptionExpiresAt']?.toString(),
      activatedAt: json['activatedAt']?.toString(),
      apiKeyAccessType: rawApiType,
      apiMonthlyLimit: parsedApiLimit,
      isUnlimitedApiAccess: parsedUnlimited,
      installationId: json['installationId']?.toString() ?? '',
      entitlementId: json['entitlementId']?.toString() ?? '',
      issuedAt: json['issuedAt']?.toString() ?? '',
      appName: json['appName']?.toString() ?? 'PharmaPro',
      signature: json['signature']?.toString() ?? '',
    );
  }

  /// Extracts API Key Access metadata from /api/activation/verify or /api/activation/sync payloads.
  static ({
    String? apiKeyAccessType,
    int? apiMonthlyLimit,
    bool? isUnlimitedApiAccess,
  }) extractApiAccessFromPayload(Map<String, dynamic> json) {
    final entMap = json['entitlement'] is Map<String, dynamic>
        ? json['entitlement'] as Map<String, dynamic>
        : null;
    final quotaMap = json['apiQuota'] is Map<String, dynamic>
        ? json['apiQuota'] as Map<String, dynamic>
        : (json['quota'] is Map<String, dynamic>
              ? json['quota'] as Map<String, dynamic>
              : null);

    final rawType =
        (quotaMap?['apiKeyAccessType'] ??
                quotaMap?['accessType'] ??
                json['apiKeyAccessType'] ??
                entMap?['apiKeyAccessType'])
            ?.toString()
            .trim()
            .toUpperCase();

    final rawUnlim =
        quotaMap?['isUnlimited'] ??
        json['isUnlimitedApiAccess'] ??
        entMap?['isUnlimitedApiAccess'];
    bool? isUnlimited;
    if (rawUnlim != null) {
      isUnlimited =
          rawUnlim == true ||
          rawUnlim == 1 ||
          rawUnlim == '1' ||
          rawUnlim == 'true';
    } else if (rawType != null && rawType.isNotEmpty) {
      isUnlimited = rawType == 'UNLIMITED';
    }

    int? parsePositiveInt(dynamic v) {
      final parsed = v is int
          ? v
          : (v is num ? v.toInt() : int.tryParse(v?.toString().trim() ?? ''));
      return (parsed != null && parsed >= 1) ? parsed : null;
    }

    final rawLimit =
        parsePositiveInt(quotaMap?['limit']) ??
        parsePositiveInt(quotaMap?['monthlyLimit']) ??
        parsePositiveInt(json['apiMonthlyLimit']) ??
        parsePositiveInt(entMap?['apiMonthlyLimit']);

    final String? resolvedType = (rawType == 'UNLIMITED' || rawType == 'LIMITED')
        ? rawType
        : (isUnlimited != null ? (isUnlimited ? 'UNLIMITED' : 'LIMITED') : null);

    final int? resolvedLimit =
        rawLimit ??
        (resolvedType != null ? (resolvedType == 'UNLIMITED' ? 20 : 4) : null);

    return (
      apiKeyAccessType: resolvedType,
      apiMonthlyLimit: resolvedLimit,
      isUnlimitedApiAccess:
          isUnlimited ?? (resolvedType != null ? resolvedType == 'UNLIMITED' : null),
    );
  }
}

/// Legacy activation state for backward compatibility with older tests and components.
enum ActivationState {
  unactivated,
  activationRequested,
  activated,
  trialExpired,
  installationLocked;

  String toStorageString() => name;
}

/// Persistent record tracking the local installation identity and activation details.
class ActivationRecord {
  final LicenseState licenseState;
  final ActivationState state;
  final String installationId;
  final String? requestId;
  final String? customerId;
  final String? customerName;
  final String? customerEmail;
  final String? customerMobile;
  final String? planType;
  final bool isPermanent;
  final int? subscriptionDurationMonths;
  final String? subscriptionStartedAt;
  final String? subscriptionExpiresAt;
  final String? expiresAt;
  final String? activatedAt;
  final String? signature;
  final String? message;
  final String? entitlementToken;
  final Entitlement? entitlement;

  ActivationRecord({
    LicenseState? licenseState,
    dynamic state,
    required this.installationId,
    this.requestId,
    this.customerId,
    this.customerName,
    this.customerEmail,
    this.customerMobile,
    this.planType,
    this.isPermanent = false,
    this.subscriptionDurationMonths,
    this.subscriptionStartedAt,
    this.subscriptionExpiresAt,
    this.expiresAt,
    this.activatedAt,
    this.signature,
    this.message,
    this.entitlementToken,
    this.entitlement,
  }) : licenseState =
           licenseState ??
           (state is LicenseState
               ? state
               : state == ActivationState.activated
               ? LicenseState.activePaid
               : state == ActivationState.trialExpired
               ? LicenseState.expiredTrial
               : state == ActivationState.installationLocked
               ? LicenseState.locked
               : LicenseState.notActivated),
       state = (state is ActivationState)
           ? state
           : ((licenseState ?? (state is LicenseState ? state : null)) ==
                     LicenseState.activePaid ||
                 (licenseState ?? (state is LicenseState ? state : null)) ==
                     LicenseState.activeTrial)
           ? ActivationState.activated
           : (licenseState ?? (state is LicenseState ? state : null)) ==
                 LicenseState.expiredTrial
           ? ActivationState.trialExpired
           : (licenseState ?? (state is LicenseState ? state : null)) ==
                 LicenseState.locked
           ? ActivationState.installationLocked
           : (requestId != null && requestId.isNotEmpty
                 ? ActivationState.activationRequested
                 : ActivationState.unactivated);

  bool get isActivated => licenseState.isAccessPermitted;
  bool get isRequested =>
      (state == ActivationState.activationRequested ||
          licenseState == LicenseState.notActivated) &&
      requestId != null &&
      requestId!.isNotEmpty;

  ActivationRecord copyWith({
    LicenseState? licenseState,
    dynamic state,
    String? installationId,
    String? requestId,
    String? customerId,
    String? customerName,
    String? customerEmail,
    String? customerMobile,
    String? planType,
    bool? isPermanent,
    int? subscriptionDurationMonths,
    String? subscriptionStartedAt,
    String? subscriptionExpiresAt,
    String? expiresAt,
    String? activatedAt,
    String? signature,
    String? message,
    String? entitlementToken,
    Entitlement? entitlement,
  }) {
    return ActivationRecord(
      licenseState:
          licenseState ??
          (state is LicenseState
              ? state
              : (state == null ? this.licenseState : null)),
      state: state ?? (licenseState == null ? this.state : null),
      installationId: installationId ?? this.installationId,
      requestId: requestId ?? this.requestId,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      customerEmail: customerEmail ?? this.customerEmail,
      customerMobile: customerMobile ?? this.customerMobile,
      planType: planType ?? this.planType,
      isPermanent: isPermanent ?? this.isPermanent,
      subscriptionDurationMonths:
          subscriptionDurationMonths ?? this.subscriptionDurationMonths,
      subscriptionStartedAt:
          subscriptionStartedAt ?? this.subscriptionStartedAt,
      subscriptionExpiresAt:
          subscriptionExpiresAt ?? this.subscriptionExpiresAt,
      expiresAt: expiresAt ?? this.expiresAt,
      activatedAt: activatedAt ?? this.activatedAt,
      signature: signature ?? this.signature,
      message: message ?? this.message,
      entitlementToken: entitlementToken ?? this.entitlementToken,
      entitlement: entitlement ?? this.entitlement,
    );
  }

  Map<String, dynamic> toJson() => {
    'state': state.name,
    'licenseState': licenseState.name,
    'installationId': installationId,
    if (requestId != null) 'requestId': requestId,
    if (customerId != null) 'customerId': customerId,
    if (customerName != null) 'customerName': customerName,
    if (customerEmail != null) 'customerEmail': customerEmail,
    if (customerMobile != null) 'customerMobile': customerMobile,
    if (planType != null) 'planType': planType,
    'isPermanent': isPermanent,
    if (subscriptionDurationMonths != null)
      'subscriptionDurationMonths': subscriptionDurationMonths,
    if (subscriptionStartedAt != null)
      'subscriptionStartedAt': subscriptionStartedAt,
    if (subscriptionExpiresAt != null)
      'subscriptionExpiresAt': subscriptionExpiresAt,
    if (expiresAt != null) 'expiresAt': expiresAt,
    if (activatedAt != null) 'activatedAt': activatedAt,
    if (signature != null) 'signature': signature,
    if (message != null) 'message': message,
    if (entitlementToken != null) 'entitlementToken': entitlementToken,
    if (entitlement != null) 'entitlement': entitlement!.toJson(),
  };

  factory ActivationRecord.fromJson(Map<String, dynamic> json) {
    LicenseState resolvedLicense = LicenseState.notActivated;
    final licStr = json['licenseState']?.toString();
    for (final s in LicenseState.values) {
      if (s.name == licStr) {
        resolvedLicense = s;
        break;
      }
    }

    ActivationState resolvedState = ActivationState.unactivated;
    final stateStr = json['state']?.toString();
    for (final s in ActivationState.values) {
      if (s.name == stateStr ||
          (stateStr == 'activated' && s == ActivationState.activated)) {
        resolvedState = s;
        break;
      }
    }

    if (json['licenseState'] == null &&
        resolvedState == ActivationState.activated) {
      resolvedLicense = LicenseState.activePaid;
    }

    Entitlement? ent;
    if (json['entitlement'] is Map<String, dynamic>) {
      ent = Entitlement.fromJson(json['entitlement'] as Map<String, dynamic>);
    }

    final isPerm =
        json['isPermanent'] == true ||
        json['isPermanent'] == 1 ||
        json['isPermanent'] == '1' ||
        json['isPermanent'] == 'true' ||
        ent?.isPermanent == true;

    return ActivationRecord(
      licenseState: resolvedLicense,
      state: resolvedState,
      installationId: json['installationId']?.toString() ?? '',
      requestId: json['requestId']?.toString(),
      customerId: json['customerId']?.toString(),
      customerName: json['customerName']?.toString(),
      customerEmail: json['customerEmail']?.toString(),
      customerMobile: json['customerMobile']?.toString(),
      planType: json['planType']?.toString() ?? ent?.planType,
      isPermanent: isPerm,
      subscriptionDurationMonths: json['subscriptionDurationMonths'] is int
          ? json['subscriptionDurationMonths'] as int
          : int.tryParse(
                  json['subscriptionDurationMonths']?.toString() ?? '',
                ) ??
                ent?.subscriptionDurationMonths,
      subscriptionStartedAt:
          json['subscriptionStartedAt']?.toString() ??
          ent?.subscriptionStartedAt,
      subscriptionExpiresAt:
          json['subscriptionExpiresAt']?.toString() ??
          ent?.subscriptionExpiresAt,
      expiresAt: json['expiresAt']?.toString(),
      activatedAt: json['activatedAt']?.toString(),
      signature: json['signature']?.toString(),
      message: json['message']?.toString(),
      entitlementToken: json['entitlementToken']?.toString(),
      entitlement: ent,
    );
  }
}

/// Result returned from the /api/activation/customer/validate endpoint.
class CustomerValidationResult {
  final bool success;
  final String? customerId;
  final String? customerName;
  final String? shopAddress;
  final String? message;
  final String? error;
  final bool isNetworkError;
  final bool isRateLimited;

  const CustomerValidationResult({
    required this.success,
    this.customerId,
    this.customerName,
    this.shopAddress,
    this.message,
    this.error,
    this.isNetworkError = false,
    this.isRateLimited = false,
  });
}

/// Result returned from the /api/activation/request endpoint.
class ActivationRequestResult {
  final bool success;
  final String? requestId;
  final String? customerId;
  final String? customerName;
  final String? accountType;
  final String? planType;
  final bool isPermanent;
  final String? trialDuration;
  final String? trialStatus;
  final int? subscriptionDurationMonths;
  final String? subscriptionStartedAt;
  final String? subscriptionExpiresAt;
  final String? expiresAt;
  final bool isExisting;
  final String? message;
  final String? error;
  final bool isNetworkError;
  final bool isRateLimited;
  final bool isInstallationLocked;

  const ActivationRequestResult({
    required this.success,
    this.requestId,
    this.customerId,
    this.customerName,
    this.accountType,
    this.planType,
    this.isPermanent = false,
    this.trialDuration,
    this.trialStatus,
    this.subscriptionDurationMonths,
    this.subscriptionStartedAt,
    this.subscriptionExpiresAt,
    this.expiresAt,
    this.isExisting = false,
    this.message,
    this.error,
    this.isNetworkError = false,
    this.isRateLimited = false,
    this.isInstallationLocked = false,
  });
}

/// Result returned from the /api/activation/verify endpoint.
class ActivationVerifyResult {
  final bool success;
  final String status; // 'activated', 'invalid', 'already_used', 'locked', 'expired', 'error'
  final String? customerId;
  final String? customerName;
  final String? accountType;
  final String? planType;
  final bool isPermanent;
  final int? subscriptionDurationMonths;
  final String? subscriptionStartedAt;
  final String? subscriptionExpiresAt;
  final String? activatedAt;
  final String? apiKeyAccessType;
  final int? apiMonthlyLimit;
  final bool isUnlimitedApiAccess;
  final Entitlement? entitlement;
  final String? entitlementToken;
  final String? message;
  final String? error;
  final int? remainingAttempts;
  final int? retryAfterMinutes;
  final bool isNetworkError;
  final bool isInstallationLocked;

  const ActivationVerifyResult({
    required this.success,
    required this.status,
    this.customerId,
    this.customerName,
    this.accountType,
    this.planType,
    this.isPermanent = false,
    this.subscriptionDurationMonths,
    this.subscriptionStartedAt,
    this.subscriptionExpiresAt,
    this.activatedAt,
    this.apiKeyAccessType,
    this.apiMonthlyLimit,
    this.isUnlimitedApiAccess = false,
    this.entitlement,
    this.entitlementToken,
    this.message,
    this.error,
    this.remainingAttempts,
    this.retryAfterMinutes,
    this.isNetworkError = false,
    this.isInstallationLocked = false,
  });
}

/// Result returned from the /api/activation/sync endpoint.
class SyncResult {
  final bool success;
  final String status; // 'active', 'trial_active', 'active_paid', 'trial_expired', 'subscription_expired', 'installation_locked', 'error'
  final String? accountType;
  final String? planType;
  final bool isPermanent;
  final int? subscriptionDurationMonths;
  final String? subscriptionStartedAt;
  final String? subscriptionExpiresAt;
  final String? entitlementStatus;
  final String? serverTime;
  final String? apiKeyAccessType;
  final int? apiMonthlyLimit;
  final bool isUnlimitedApiAccess;
  final Entitlement? entitlement;
  final String? entitlementToken;
  final String? error;
  final bool isNetworkError;
  final bool isExpired;
  final bool isLocked;

  const SyncResult({
    required this.success,
    required this.status,
    this.accountType,
    this.planType,
    this.isPermanent = false,
    this.subscriptionDurationMonths,
    this.subscriptionStartedAt,
    this.subscriptionExpiresAt,
    this.entitlementStatus,
    this.serverTime,
    this.apiKeyAccessType,
    this.apiMonthlyLimit,
    this.isUnlimitedApiAccess = false,
    this.entitlement,
    this.entitlementToken,
    this.error,
    this.isNetworkError = false,
    this.isExpired = false,
    this.isLocked = false,
  });
}

/// Local secure licensing checkpoint tracking monotonic elapsed time and reboot detection.
class LicenseCheckpoint {
  final int remainingDurationMs;
  final int elapsedRealtimeAtSyncMs;
  final int bootTimeAtSyncMs;
  final DateTime lastTrustedWallClockUtc;
  final DateTime serverTimeAtSyncUtc;
  final bool rebootRequiresOnline;
  final String entitlementStatus;
  final String? planType;

  const LicenseCheckpoint({
    required this.remainingDurationMs,
    required this.elapsedRealtimeAtSyncMs,
    required this.bootTimeAtSyncMs,
    required this.lastTrustedWallClockUtc,
    required this.serverTimeAtSyncUtc,
    this.rebootRequiresOnline = false,
    required this.entitlementStatus,
    this.planType,
  });

  Map<String, dynamic> toJson() => {
    'remainingDurationMs': remainingDurationMs,
    'elapsedRealtimeAtSyncMs': elapsedRealtimeAtSyncMs,
    'bootTimeAtSyncMs': bootTimeAtSyncMs,
    'lastTrustedWallClockUtc': lastTrustedWallClockUtc.toIso8601String(),
    'serverTimeAtSyncUtc': serverTimeAtSyncUtc.toIso8601String(),
    'rebootRequiresOnline': rebootRequiresOnline,
    'entitlementStatus': entitlementStatus,
    if (planType != null) 'planType': planType,
  };

  factory LicenseCheckpoint.fromJson(
    Map<String, dynamic> json,
  ) => LicenseCheckpoint(
    remainingDurationMs: (json['remainingDurationMs'] as num).toInt(),
    elapsedRealtimeAtSyncMs: (json['elapsedRealtimeAtSyncMs'] as num).toInt(),
    bootTimeAtSyncMs: (json['bootTimeAtSyncMs'] as num).toInt(),
    lastTrustedWallClockUtc: DateTime.parse(
      json['lastTrustedWallClockUtc'].toString(),
    ),
    serverTimeAtSyncUtc: DateTime.parse(json['serverTimeAtSyncUtc'].toString()),
    rebootRequiresOnline: json['rebootRequiresOnline'] == true,
    entitlementStatus: json['entitlementStatus']?.toString() ?? 'ACTIVE',
    planType: json['planType']?.toString(),
  );

  LicenseCheckpoint copyWith({
    int? remainingDurationMs,
    int? elapsedRealtimeAtSyncMs,
    int? bootTimeAtSyncMs,
    DateTime? lastTrustedWallClockUtc,
    DateTime? serverTimeAtSyncUtc,
    bool? rebootRequiresOnline,
    String? entitlementStatus,
    String? planType,
  }) {
    return LicenseCheckpoint(
      remainingDurationMs: remainingDurationMs ?? this.remainingDurationMs,
      elapsedRealtimeAtSyncMs:
          elapsedRealtimeAtSyncMs ?? this.elapsedRealtimeAtSyncMs,
      bootTimeAtSyncMs: bootTimeAtSyncMs ?? this.bootTimeAtSyncMs,
      lastTrustedWallClockUtc:
          lastTrustedWallClockUtc ?? this.lastTrustedWallClockUtc,
      serverTimeAtSyncUtc: serverTimeAtSyncUtc ?? this.serverTimeAtSyncUtc,
      rebootRequiresOnline: rebootRequiresOnline ?? this.rebootRequiresOnline,
      entitlementStatus: entitlementStatus ?? this.entitlementStatus,
      planType: planType ?? this.planType,
    );
  }
}

/// Represents an offline-computable countdown and local reminder
/// for the pharmacy's plan or subscription expiry.
class PlanExpiryCountdown {
  final int daysRemaining;
  final String message;
  final bool isExpired;
  final DateTime? expiryDate;
  final bool isClockRollback;

  const PlanExpiryCountdown({
    required this.daysRemaining,
    required this.message,
    required this.isExpired,
    this.expiryDate,
    this.isClockRollback = false,
  });

  bool get isTomorrow => daysRemaining == 1;
  bool get isExpiringSoon => !isExpired && daysRemaining <= 3;

  Map<String, dynamic> toJson() => {
    'daysRemaining': daysRemaining,
    'message': message,
    'isExpired': isExpired,
    'expiryDate': expiryDate?.toIso8601String(),
    'isClockRollback': isClockRollback,
  };
}
