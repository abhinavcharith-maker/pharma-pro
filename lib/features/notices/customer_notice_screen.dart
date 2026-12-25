import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/support_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

/// Full-screen authoritative customer notice presentation overlay.
class CustomerNoticeScreen extends ConsumerStatefulWidget {
  final CustomerNotice notice;

  const CustomerNoticeScreen({super.key, required this.notice});

  @override
  ConsumerState<CustomerNoticeScreen> createState() =>
      _CustomerNoticeScreenState();
}

class _CustomerNoticeScreenState extends ConsumerState<CustomerNoticeScreen> {
  bool _isAcknowledging = false;

  Future<void> _handleAcknowledge() async {
    if (_isAcknowledging) return;
    setState(() => _isAcknowledging = true);
    HapticFeedback.lightImpact();

    try {
      final db = ref.read(databaseProvider);
      await CustomerNoticeService.acknowledgeNotice(
        notice: widget.notice,
        db: db,
      );
    } catch (_) {
      // Local dismissal still proceeds so user is never permanently blocked.
    } finally {
      if (mounted) {
        ref
            .read(customerNoticeQueueProvider.notifier)
            .dismissNotice(widget.notice.noticeId);
        setState(() => _isAcknowledging = false);
      }
    }
  }

  Future<void> _openUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the link on this device.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _callCustomerCare() async {
    try {
      await launchUrl(
        SupportConfig.phoneUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'You can call Customer Care at ${SupportConfig.formattedSupportPhone}.',
            ),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    }
  }

  ({Color color, Color bgColor, IconData icon, String label}) _styleForType(
    String type,
  ) {
    switch (type.toLowerCase()) {
      case 'urgent':
      case 'critical':
      case 'error':
      case 'alert':
        return (
          color: AppColors.error,
          bgColor: AppColors.errorBg,
          icon: LucideIcons.alertTriangle,
          label: 'URGENT NOTICE',
        );
      case 'warning':
      case 'billing':
      case 'maintenance':
        return (
          color: AppColors.warning,
          bgColor: AppColors.warningBg,
          icon: LucideIcons.alertCircle,
          label: 'IMPORTANT NOTICE',
        );
      case 'update':
        return (
          color: AppColors.primary,
          bgColor: AppColors.primarySoft,
          icon: LucideIcons.sparkles,
          label: 'APP UPDATE NOTICE',
        );
      default:
        return (
          color: AppColors.primary,
          bgColor: AppColors.primarySoft,
          icon: LucideIcons.bellRing,
          label: 'OFFICIAL NOTICE',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = _styleForType(widget.notice.noticeType);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppRadii.xl),
                    border: Border.all(color: AppColors.border),
                    boxShadow: AppShadows.medium,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Brand header
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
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
                                  SupportConfig.companyName,
                                  style: GoogleFonts.outfit(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primaryDark,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                                Text(
                                  'Pharma Pro Plus Customer Communication',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),

                      // Severity pill
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: style.bgColor,
                          borderRadius: BorderRadius.circular(AppRadii.full),
                          border: Border.all(
                            color: style.color.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(style.icon, size: 14, color: style.color),
                            const SizedBox(width: 6),
                            Text(
                              style.label,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: style.color,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Notice Title
                      Text(
                        widget.notice.title.isNotEmpty
                            ? widget.notice.title
                            : 'Important Notice',
                        style: GoogleFonts.outfit(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Notice Message
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: SelectableText(
                          widget.notice.message,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppColors.textPrimary,
                            height: 1.5,
                          ),
                        ),
                      ),

                      if (widget.notice.actionUrl != null &&
                          widget.notice.actionUrl!.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _openUrl(widget.notice.actionUrl!),
                            icon: const Icon(LucideIcons.externalLink, size: 16),
                            label: Text(
                              widget.notice.actionLabel ?? 'Open Link',
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 18),

                      // Primary Acknowledge Button
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: _isAcknowledging
                              ? null
                              : _handleAcknowledge,
                          icon: _isAcknowledging
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(LucideIcons.checkCircle2, size: 18),
                          label: Text(
                            _isAcknowledging
                                ? 'ACKNOWLEDGING...'
                                : 'I UNDERSTAND & CONTINUE',
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 16),
                      const Divider(height: 1, color: AppColors.border),
                      const SizedBox(height: 12),

                      // Support contact strip
                      Row(
                        children: [
                          const Icon(
                            LucideIcons.headphones,
                            size: 15,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Need help? Contact Customer Care: ${SupportConfig.formattedSupportPhone}',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _callCustomerCare,
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                            ),
                            child: Text(
                              'Call',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
