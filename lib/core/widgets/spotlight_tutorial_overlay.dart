import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';

/// Interactive spotlight overlay that dims the surrounding interface while
/// cutting out a highlighted aperture around [targetKey] and presenting a
/// clear instructional card with Skip and optional Next Action controls.
class SpotlightTutorialOverlay extends StatefulWidget {
  final GlobalKey targetKey;
  final String stepBadge;
  final String title;
  final String instruction;
  final String? nextActionLabel;
  final VoidCallback? onNextAction;
  final VoidCallback onSkip;

  const SpotlightTutorialOverlay({
    super.key,
    required this.targetKey,
    required this.stepBadge,
    required this.title,
    required this.instruction,
    this.nextActionLabel,
    this.onNextAction,
    required this.onSkip,
  });

  @override
  State<SpotlightTutorialOverlay> createState() =>
      _SpotlightTutorialOverlayState();
}

class _SpotlightTutorialOverlayState extends State<SpotlightTutorialOverlay> {
  Rect? _targetRect;

  @override
  void initState() {
    super.initState();
    _scheduleTargetMeasurement();
  }

  @override
  void didUpdateWidget(covariant SpotlightTutorialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetKey != widget.targetKey ||
        oldWidget.stepBadge != widget.stepBadge) {
      _scheduleTargetMeasurement();
    }
  }

  void _scheduleTargetMeasurement() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measureTarget();
    });
  }

  void _measureTarget() {
    final targetContext = widget.targetKey.currentContext;
    if (targetContext == null) {
      if (_targetRect != null && mounted) {
        setState(() => _targetRect = null);
      }
      return;
    }
    final renderObj = targetContext.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) return;

    final offset = renderObj.localToGlobal(Offset.zero);
    final rawRect = offset & renderObj.size;
    final inflated = rawRect.inflate(6.0);

    if (_targetRect != inflated && mounted) {
      setState(() => _targetRect = inflated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenSize = media.size;
    final safeTop = media.padding.top + 12;
    final safeBottom = media.padding.bottom + 16;

    final rect = _targetRect;
    final bool placeCardAbove =
        rect != null && rect.center.dy > screenSize.height * 0.55;

    final cardWidget = _buildInstructionCard();

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Visual scrim with spotlight cutout (never blocks touches itself)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _SpotlightScrimPainter(
                  targetRect: rect,
                  scrimColor: const Color(0xFF0A2540).withValues(alpha: 0.72),
                  highlightColor: AppColors.primaryVibrant,
                ),
              ),
            ),
          ),

          // Block stray taps outside the spotlight cutout while allowing direct
          // interaction with the spotlighted widget itself (e.g. Save button).
          if (rect != null) ...[
            if (rect.top > 0)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: math.max(0, rect.top),
                child: const AbsorbPointer(child: SizedBox.expand()),
              ),
            if (rect.bottom < screenSize.height)
              Positioned(
                left: 0,
                right: 0,
                top: rect.bottom,
                bottom: 0,
                child: const AbsorbPointer(child: SizedBox.expand()),
              ),
            if (rect.left > 0)
              Positioned(
                left: 0,
                top: math.max(0, rect.top),
                width: math.max(0, rect.left),
                height: math.max(0, rect.height),
                child: const AbsorbPointer(child: SizedBox.expand()),
              ),
            if (rect.right < screenSize.width)
              Positioned(
                left: rect.right,
                right: 0,
                top: math.max(0, rect.top),
                height: math.max(0, rect.height),
                child: const AbsorbPointer(child: SizedBox.expand()),
              ),
          ] else
            const Positioned.fill(
              child: AbsorbPointer(child: SizedBox.expand()),
            ),

          // Positioned instructional card
          if (rect != null)
            Positioned(
              left: 16,
              right: 16,
              top: placeCardAbove
                  ? null
                  : math.min(
                      rect.bottom + 14,
                      math.max(safeTop, screenSize.height - 260),
                    ),
              bottom: placeCardAbove
                  ? math.min(
                      screenSize.height - rect.top + 14,
                      math.max(safeBottom, screenSize.height - 260),
                    )
                  : null,
              child: SafeArea(
                top: !placeCardAbove ? false : true,
                bottom: placeCardAbove ? false : true,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: cardWidget,
                  ),
                ),
              ),
            )
          else
            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: cardWidget,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInstructionCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: AppColors.primaryVibrant.withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: AppShadows.elevated,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                  border: Border.all(
                    color: AppColors.primaryVibrant.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.sparkles,
                      size: 12,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      widget.stepBadge,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: widget.onSkip,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                ),
                child: Text(
                  'Skip Tutorial',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            widget.title,
            style: GoogleFonts.outfit(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.instruction,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppColors.textSecondary,
              height: 1.45,
            ),
          ),
          if (widget.nextActionLabel != null &&
              widget.onNextAction != null) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: widget.onNextAction,
                icon: const Icon(LucideIcons.arrowRight, size: 16),
                label: Text(
                  widget.nextActionLabel!,
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpotlightScrimPainter extends CustomPainter {
  final Rect? targetRect;
  final Color scrimColor;
  final Color highlightColor;

  const _SpotlightScrimPainter({
    required this.targetRect,
    required this.scrimColor,
    required this.highlightColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullPath = Path()..addRect(Offset.zero & size);
    final scrimPaint = Paint()..color = scrimColor;

    final rect = targetRect;
    if (rect == null) {
      canvas.drawPath(fullPath, scrimPaint);
      return;
    }

    final cutoutRRect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(14),
    );
    final cutoutPath = Path()..addRRect(cutoutRRect);
    final combined = Path.combine(
      PathOperation.difference,
      fullPath,
      cutoutPath,
    );
    canvas.drawPath(combined, scrimPaint);

    final glowPaint = Paint()
      ..color = highlightColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0;
    canvas.drawRRect(cutoutRRect, glowPaint);

    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawRRect(cutoutRRect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightScrimPainter oldDelegate) {
    return oldDelegate.targetRect != targetRect ||
        oldDelegate.scrimColor != scrimColor ||
        oldDelegate.highlightColor != highlightColor;
  }
}
