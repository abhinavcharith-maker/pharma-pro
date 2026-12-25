import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/activation_config.dart';
import '../../../core/config/support_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/reusable_widgets.dart';

class _AppUpdateInfo {
  final String latestVersion;
  final String downloadUrl;
  final String? releaseNotes;
  final bool isMandatory;
  final bool updateAvailable;

  const _AppUpdateInfo({
    required this.latestVersion,
    required this.downloadUrl,
    this.releaseNotes,
    this.isMandatory = false,
    required this.updateAvailable,
  });
}

/// Support, Customer Care, and ZERONNN TECHNOLOGIES App Update Check Card
/// rendered in Profile / Settings.
class CheckForUpdatesSection extends StatefulWidget {
  const CheckForUpdatesSection({super.key});

  @override
  State<CheckForUpdatesSection> createState() => _CheckForUpdatesSectionState();
}

class _CheckForUpdatesSectionState extends State<CheckForUpdatesSection> {
  bool _isChecking = false;
  String? _statusMessage;
  bool _statusIsError = false;
  bool _updateAvailable = false;
  _AppUpdateInfo? _latestUpdate;

  static int _compareVersions(String a, String b) {
    final partsA = a
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'\D'), '')) ?? 0)
        .toList();
    final partsB = b
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'\D'), '')) ?? 0)
        .toList();
    final maxLen = partsA.length > partsB.length
        ? partsA.length
        : partsB.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < partsA.length ? partsA[i] : 0;
      final vb = i < partsB.length ? partsB[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  Future<void> _checkForUpdates() async {
    if (_isChecking) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isChecking = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = ActivationConfig.connectTimeout;
      final uri = Uri.parse(ActivationConfig.activeUpdateUrl).replace(
        queryParameters: {
          'appId': ActivationConfig.currentAppId,
          'currentVersion': ActivationConfig.appVersion,
          'platform': ActivationConfig.currentPlatform,
        },
      );

      final request = await client
          .getUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.set('Accept', 'application/json');
      request.headers.set(
        'User-Agent',
        '${ActivationConfig.appName}/${ActivationConfig.appVersion} Mobile',
      );

      final response = await request.close().timeout(
        ActivationConfig.responseTimeout,
      );
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        throw HttpException('Update server responded with ${response.statusCode}');
      }

      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final latestVersion =
          (decoded['latestVersion'] ??
                  decoded['version'] ??
                  decoded['versionName'] ??
                  ActivationConfig.appVersion)
              .toString()
              .trim();
      final downloadUrl =
          (decoded['downloadUrl'] ??
                  decoded['apkUrl'] ??
                  decoded['url'] ??
                  ActivationConfig.pharmaproPlusLatestApkUrl)
              .toString()
              .trim();
      final releaseNotes =
          (decoded['releaseNotes'] ?? decoded['changelog'] ?? decoded['notes'])
              ?.toString()
              .trim();
      final isMandatory =
          decoded['mandatory'] == true || decoded['forceUpdate'] == true;
      final hasNewer =
          decoded['updateAvailable'] == true ||
          _compareVersions(latestVersion, ActivationConfig.appVersion) > 0;

      final info = _AppUpdateInfo(
        latestVersion: latestVersion,
        downloadUrl: downloadUrl.isNotEmpty
            ? downloadUrl
            : ActivationConfig.pharmaproPlusLatestApkUrl,
        releaseNotes: releaseNotes,
        isMandatory: isMandatory,
        updateAvailable: hasNewer,
      );

      if (!mounted) return;
      setState(() {
        _isChecking = false;
        _latestUpdate = info;
        _updateAvailable = hasNewer;
        _statusIsError = false;
        _statusMessage = hasNewer
            ? 'New version v${info.latestVersion} is available!'
            : 'You are on the latest version (v${ActivationConfig.appVersion}).';
      });

      if (hasNewer) {
        await _showUpdateDialog(info);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isChecking = false;
        _statusIsError = true;
        _statusMessage =
            'Could not reach update server. Please check your internet connection and try again.';
      });
    } finally {
      client?.close();
    }
  }

  Future<void> _launchExternalUri(Uri uri, {String? fallbackMessage}) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) return;
      final fallback = await launchUrl(uri, mode: LaunchMode.platformDefault);
      if (fallback) return;
    } catch (_) {
      // Handled below
    }
    if (mounted && fallbackMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(fallbackMessage),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _openCustomerCarePhone() async {
    HapticFeedback.lightImpact();
    await _launchExternalUri(
      SupportConfig.phoneUri,
      fallbackMessage:
          'Unable to open dialer. You can call Customer Care at ${SupportConfig.formattedSupportPhone}.',
    );
  }

  Future<void> _openCustomerCareWhatsApp() async {
    HapticFeedback.lightImpact();
    try {
      final openedApp = await launchUrl(
        SupportConfig.whatsAppDeepUri,
        mode: LaunchMode.externalApplication,
      );
      if (openedApp) return;

      final openedWeb = await launchUrl(
        SupportConfig.whatsAppUri,
        mode: LaunchMode.externalApplication,
      );
      if (openedWeb) return;
    } catch (_) {
      // Fall through to SnackBar
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'WhatsApp is not installed or could not be opened. You can call Customer Care at ${SupportConfig.formattedSupportPhone}.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
    }
  }

  Future<void> _openCompanyWebsite() async {
    HapticFeedback.lightImpact();
    await _launchExternalUri(
      SupportConfig.websiteUri,
      fallbackMessage: 'Unable to open ${SupportConfig.websiteDisplayUrl}.',
    );
  }

  Future<void> _showUpdateDialog(_AppUpdateInfo info) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        backgroundColor: AppColors.surface,
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
              ),
              child: Image.asset(
                SupportConfig.companyLogoAsset,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Update Available',
                    style: GoogleFonts.outfit(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    'v${ActivationConfig.appVersion} → v${info.latestVersion}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A newer release of Pharma Pro Plus is ready to download from ${SupportConfig.companyName}.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            if (info.releaseNotes != null && info.releaseNotes!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  info.releaseNotes!,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!info.isMandatory)
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Later'),
            ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              final downloadUri = Uri.tryParse(info.downloadUrl);
              if (downloadUri != null) {
                _launchExternalUri(
                  downloadUri,
                  fallbackMessage:
                      'Could not open update download link. Visit ${SupportConfig.websiteDisplayUrl}.',
                );
              }
            },
            icon: const Icon(LucideIcons.download, size: 16),
            label: const Text('Download Update'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCompanyInfoDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        backgroundColor: AppColors.surface,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
                boxShadow: AppShadows.soft,
              ),
              child: Image.asset(
                SupportConfig.companyLogoAsset,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              SupportConfig.companyName,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryDark,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Pharma Pro Plus • v${ActivationConfig.appVersion}',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Customer Care: ${SupportConfig.formattedSupportPhone}\nWebsite: ${SupportConfig.websiteDisplayUrl}',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openCompanyWebsite();
            },
            child: const Text('Visit Website'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TactileCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with ZERONNN Technologies Logo
          Row(
            children: [
              GestureDetector(
                onTap: _showCompanyInfoDialog,
                child: Container(
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Image.asset(
                    SupportConfig.companyLogoAsset,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'App Updates & Support',
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      '${SupportConfig.companyName} • v${ActivationConfig.appVersion}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryLight,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'About ${SupportConfig.companyName}',
                onPressed: _showCompanyInfoDialog,
                icon: const Icon(
                  LucideIcons.info,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Check for Updates Action Button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isChecking ? null : _checkForUpdates,
              icon: _isChecking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Icon(
                      _updateAvailable
                          ? LucideIcons.download
                          : LucideIcons.refreshCw,
                      size: 16,
                    ),
              label: Text(
                _isChecking
                    ? 'Checking for Updates...'
                    : (_updateAvailable && _latestUpdate != null
                          ? 'Update Available (v${_latestUpdate!.latestVersion})'
                          : 'Check for Updates'),
                style: GoogleFonts.outfit(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _updateAvailable
                    ? AppColors.success
                    : AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),

          if (_statusMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: _statusIsError
                    ? AppColors.errorBg
                    : (_updateAvailable
                          ? AppColors.successBg
                          : AppColors.primarySoft),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color:
                      (_statusIsError
                              ? AppColors.error
                              : (_updateAvailable
                                    ? AppColors.success
                                    : AppColors.primary))
                          .withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                _statusMessage!,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _statusIsError
                      ? AppColors.error
                      : (_updateAvailable
                            ? AppColors.success
                            : AppColors.primaryDark),
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 12),

          Text(
            'CUSTOMER CARE & SUPPORT',
            style: GoogleFonts.inter(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 8),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('btn_customer_care'),
                  onPressed: _openCustomerCarePhone,
                  icon: const Icon(LucideIcons.phoneCall, size: 15),
                  label: Text(
                    SupportConfig.formattedSupportPhone,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  key: const Key('btn_customer_care_whatsapp'),
                  onPressed: _openCustomerCareWhatsApp,
                  icon: const Icon(LucideIcons.messageCircle, size: 15),
                  label: Text(
                    'WhatsApp Care',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              onPressed: _openCompanyWebsite,
              icon: const Icon(LucideIcons.globe, size: 14),
              label: Text(
                SupportConfig.websiteDisplayUrl,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
