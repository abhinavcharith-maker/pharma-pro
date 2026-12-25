import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../theme/app_theme.dart';

// -------------------------------------------------------------
// TACTILE INTERACTIVE CARD
// -------------------------------------------------------------

class TactileCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Border? border;
  final List<BoxShadow>? shadows;
  final double borderRadius;

  const TactileCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding,
    this.margin,
    this.color,
    this.border,
    this.shadows,
    this.borderRadius = AppRadii.lg,
  });

  @override
  State<TactileCard> createState() => _TactileCardState();
}

class _TactileCardState extends State<TactileCard> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 90),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.982).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onTapDown(TapDownDetails details) {
    if (widget.onTap != null) {
      _controller.forward();
      HapticFeedback.selectionClick();
    }
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.onTap != null) {
      _controller.reverse();
    }
  }

  void _onTapCancel() {
    if (widget.onTap != null) {
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content = Container(
      margin: widget.margin,
      padding: widget.padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: widget.color ?? AppColors.surface,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: widget.border ?? Border.all(color: AppColors.border, width: 1),
        boxShadow: widget.shadows ?? AppShadows.soft,
      ),
      child: widget.child,
    );

    if (widget.onTap != null) {
      return GestureDetector(
        onTapDown: _onTapDown,
        onTapUp: _onTapUp,
        onTapCancel: _onTapCancel,
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedBuilder(
          animation: _scaleAnimation,
          builder: (context, child) => Transform.scale(
            scale: _scaleAnimation.value,
            child: child,
          ),
          child: content,
        ),
      );
    }

    return content;
  }
}

// -------------------------------------------------------------
// PRIMARY DASHBOARD ACTION CARD
// -------------------------------------------------------------

class DashboardActionCard extends StatelessWidget {
  final String title;
  final String? description;
  final IconData icon;
  final LinearGradient gradient;
  final Color iconColor;
  final VoidCallback onTap;
  final Widget? trailingBadge;

  const DashboardActionCard({
    super.key,
    required this.title,
    this.description,
    required this.icon,
    required this.gradient,
    required this.iconColor,
    required this.onTap,
    this.trailingBadge,
  });

  @override
  Widget build(BuildContext context) {
    final hasDescription = description != null && description!.trim().isNotEmpty;

    return TactileCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      borderRadius: AppRadii.xl,
      shadows: AppShadows.medium,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: gradient,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: iconColor.withValues(alpha: 0.3),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 26),
              ),
              if (trailingBadge != null)
                trailingBadge!
              else
                Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceElevated,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.arrowUpRight,
                    color: AppColors.textSecondary,
                    size: 18,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.outfit(
                  fontSize: hasDescription ? 17.5 : 18.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  letterSpacing: -0.2,
                  height: 1.2,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (hasDescription) ...[
                const SizedBox(height: 4),
                Text(
                  description!,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: AppColors.textSecondary,
                    height: 1.3,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// STATUS BADGE
// -------------------------------------------------------------

enum StockStatusType { inStock, lowStock, outOfStock, expiringSoon, expired }

class StatusBadge extends StatelessWidget {
  final StockStatusType type;
  final String? customLabel;

  const StatusBadge({
    super.key,
    required this.type,
    this.customLabel,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    IconData icon;
    String text;

    switch (type) {
      case StockStatusType.inStock:
        bg = AppColors.successBg;
        fg = AppColors.success;
        icon = LucideIcons.check;
        text = 'In Stock';
        break;
      case StockStatusType.lowStock:
        bg = AppColors.lowStockBg;
        fg = AppColors.lowStock;
        icon = LucideIcons.alertTriangle;
        text = 'Low Stock';
        break;
      case StockStatusType.outOfStock:
        bg = AppColors.outOfStockBg;
        fg = AppColors.outOfStock;
        icon = LucideIcons.alertCircle;
        text = 'Out of Stock';
        break;
      case StockStatusType.expiringSoon:
        bg = AppColors.expiringSoonBg;
        fg = AppColors.expiringSoon;
        icon = LucideIcons.clock;
        text = 'Expiring Soon';
        break;
      case StockStatusType.expired:
        bg = AppColors.expiredBg;
        fg = AppColors.expired;
        icon = LucideIcons.ban;
        text = 'Expired';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: fg.withValues(alpha: 0.25), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            customLabel ?? text,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// PLACEMENT CHIP & RESPONSIVE POPUP (§3)
// -------------------------------------------------------------

void showPlacementDialog(
  BuildContext context,
  String placement, {
  String? medicineName,
  Future<void> Function(String newPlacement)? onSavePlacement,
}) {
  HapticFeedback.lightImpact();
  final displayPlacement = placement.trim().isNotEmpty ? placement.trim() : 'Unassigned';

  if (onSavePlacement != null) {
    final controller = TextEditingController(text: placement.trim());
    bool isSaving = false;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          backgroundColor: AppColors.surface,
          surfaceTintColor: Colors.transparent,
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.primaryVibrant.withValues(alpha: 0.25),
                  ),
                ),
                child: const Icon(
                  LucideIcons.mapPin,
                  size: 20,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Medicine Placement',
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (medicineName != null &&
                        medicineName.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        medicineName.trim(),
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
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
                'STORAGE LOCATION',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textMuted,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: controller,
                autofocus: false,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  hintText: 'e.g. Rack A1, Shelf 2',
                  prefixIcon: Icon(LucideIcons.mapPin, size: 16),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSaving
                  ? null
                  : () async {
                      setDialogState(() => isSaving = true);
                      try {
                        await onSavePlacement(controller.text.trim());
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (_) {
                        if (ctx.mounted) {
                          setDialogState(() => isSaving = false);
                        }
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    ).whenComplete(controller.dispose);
    return;
  }

  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.primaryVibrant.withValues(alpha: 0.25)),
            ),
            child: const Icon(LucideIcons.mapPin, size: 20, color: AppColors.primaryDark),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Medicine Placement',
                  style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                if (medicineName != null && medicineName.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    medicineName.trim(),
                    style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      content: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: AppColors.primaryVibrant.withValues(alpha: 0.3)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'STORAGE LOCATION',
              style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.textMuted, letterSpacing: 0.5),
            ),
            const SizedBox(height: 6),
            SelectableText(
              displayPlacement,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryDark,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.primaryDark,
            textStyle: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class PlacementChip extends StatelessWidget {
  final String placement;
  final String? medicineName;
  final VoidCallback? onEdit;
  final VoidCallback? onTap;
  final Future<void> Function(String newPlacement)? onSavePlacement;

  const PlacementChip({
    super.key,
    required this.placement,
    this.medicineName,
    this.onEdit,
    this.onTap,
    this.onSavePlacement,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap:
          onTap ??
          () => showPlacementDialog(
            context,
            placement,
            medicineName: medicineName,
            onSavePlacement: onSavePlacement,
          ),
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 160),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: AppColors.primarySoft,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: Border.all(color: AppColors.primaryVibrant.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.mapPin, size: 12, color: AppColors.primaryLight),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                placement.trim().isNotEmpty ? placement.trim() : 'Unassigned',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryDark,
                ),
              ),
            ),
            if (onEdit != null) ...[
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onEdit,
                child: const Icon(LucideIcons.edit2, size: 11, color: AppColors.primaryLight),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// QUANTITY CONTROLLER
// -------------------------------------------------------------

class QuantityController extends StatefulWidget {
  final double quantity;
  final double min;
  final double max;
  final double step;
  final ValueChanged<double> onChanged;
  final void Function(double attempted)? onExceedMax;
  final bool isIntegerOnly;

  const QuantityController({
    super.key,
    required this.quantity,
    this.min = 1.0,
    required this.max,
    this.step = 1.0,
    required this.onChanged,
    this.onExceedMax,
    this.isIntegerOnly = true,
  });

  @override
  State<QuantityController> createState() => _QuantityControllerState();
}

class _QuantityControllerState extends State<QuantityController> {
  late TextEditingController _textController;
  late FocusNode _focusNode;
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    final initialText = widget.isIntegerOnly
        ? widget.quantity.toInt().toString()
        : widget.quantity.toStringAsFixed(1);
    _textController = TextEditingController(text: initialText);
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(QuantityController oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quantity != widget.quantity || oldWidget.max != widget.max) {
      final updatedText = widget.isIntegerOnly
          ? widget.quantity.toInt().toString()
          : widget.quantity.toStringAsFixed(1);
      if (_textController.text != updatedText) {
        _textController.text = updatedText;
      }
      _isEditing = false;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) {
      setState(() => _isEditing = true);
      // Auto-select all text immediately so user can type "5" to instantly replace existing "1" (§2)
      _textController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _textController.text.length,
      );
    } else {
      _applyInput();
      setState(() => _isEditing = false);
    }
  }

  void _applyInput() {
    final text = _textController.text.trim();
    final parsed = double.tryParse(text);
    if (text.isEmpty || parsed == null || parsed < widget.min) {
      final fallback = widget.min.clamp(0.0, widget.max > 0 ? widget.max : widget.min);
      _textController.text = widget.isIntegerOnly ? fallback.toInt().toString() : fallback.toStringAsFixed(1);
      widget.onChanged(fallback);
    } else if (parsed > widget.max) {
      HapticFeedback.heavyImpact();
      final clamped = widget.max;
      _textController.text = widget.isIntegerOnly ? clamped.toInt().toString() : clamped.toStringAsFixed(1);
      widget.onChanged(clamped);
      widget.onExceedMax?.call(parsed);
    } else {
      _textController.text = widget.isIntegerOnly ? parsed.toInt().toString() : parsed.toStringAsFixed(1);
      widget.onChanged(parsed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool canDecrease = widget.quantity > widget.min;
    final bool canIncrease = widget.quantity < widget.max;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: _isEditing ? AppColors.primary : AppColors.border,
          width: _isEditing ? 1.5 : 1.0,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Decrease button (-)
          IconButton(
            onPressed: canDecrease
                ? () {
                    HapticFeedback.selectionClick();
                    final newQty = (widget.quantity - widget.step).clamp(widget.min, widget.max);
                    _textController.text = widget.isIntegerOnly
                        ? newQty.toInt().toString()
                        : newQty.toStringAsFixed(1);
                    widget.onChanged(newQty);
                  }
                : null,
            icon: const Icon(LucideIcons.minus, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            splashRadius: 18,
            color: canDecrease ? AppColors.textPrimary : AppColors.textMuted,
          ),

          // Directly editable quantity container with auto-select (§2)
          Container(
            width: 48,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _isEditing ? Colors.white : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(
                color: _isEditing ? AppColors.primaryLight : AppColors.border.withValues(alpha: 0.6),
              ),
            ),
            child: TextField(
              controller: _textController,
              focusNode: _focusNode,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              cursorColor: AppColors.primary,
              cursorHeight: 18,
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                fillColor: Colors.transparent,
                filled: true,
              ),
              onTap: () {
                // Auto-select text on tap so typing immediately replaces without requiring backspace
                _textController.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: _textController.text.length,
                );
              },
              onSubmitted: (_) {
                _applyInput();
                _focusNode.unfocus();
              },
              onChanged: (val) {
                final text = val.trim();
                if (text.isEmpty) return;
                final parsed = double.tryParse(text);
                if (parsed != null) {
                  if (parsed > widget.max) {
                    widget.onExceedMax?.call(parsed);
                    widget.onChanged(widget.max);
                  } else if (parsed >= widget.min) {
                    widget.onChanged(parsed);
                  }
                }
              },
            ),
          ),

          // Increase button (+)
          IconButton(
            onPressed: () {
              if (canIncrease) {
                HapticFeedback.selectionClick();
                final newQty = (widget.quantity + widget.step).clamp(widget.min, widget.max);
                _textController.text = widget.isIntegerOnly
                    ? newQty.toInt().toString()
                    : newQty.toStringAsFixed(1);
                widget.onChanged(newQty);
              } else {
                HapticFeedback.heavyImpact();
                widget.onExceedMax?.call(widget.quantity + widget.step);
              }
            },
            icon: const Icon(LucideIcons.plus, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            splashRadius: 18,
            color: canIncrease ? AppColors.textPrimary : AppColors.textMuted,
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// SEARCH INPUT FIELD
// -------------------------------------------------------------

class SearchInputField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;
  final bool autoFocus;

  const SearchInputField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = 'Search medicine, strength, company...',
    this.onChanged,
    this.onClear,
    this.autoFocus = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: AppColors.border, width: 1.5),
        boxShadow: AppShadows.soft,
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autoFocus,
        onChanged: onChanged,
        style: GoogleFonts.inter(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          color: AppColors.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: AppColors.textMuted,
          ),
          prefixIcon: const Icon(LucideIcons.search, size: 20, color: AppColors.primaryVibrant),
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(LucideIcons.x, size: 18, color: AppColors.textSecondary),
                  onPressed: () {
                    controller.clear();
                    if (onChanged != null) onChanged!('');
                    if (onClear != null) onClear!();
                  },
                )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// EMPTY STATE VIEW
// -------------------------------------------------------------

class EmptyStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.primaryLight.withValues(alpha: 0.2)),
              ),
              child: Icon(icon, size: 36, color: AppColors.primaryLight),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              description,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: onAction,
                icon: const Icon(LucideIcons.plus, size: 18),
                label: Text(actionLabel!),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// POLISHED OPERATION SUCCESS / DESTRUCTIVE OVERLAY DIALOG (§5, §6, §7, §10, §11, §13, §17, §19)
// -------------------------------------------------------------

class OperationSuccessDialog extends StatefulWidget {
  final String title;
  final String? subtitle;
  final List<String>? changes;
  final bool isDestructive; // false = Green tick (success), true = Red tick (destructive/removal)
  final String buttonText;
  final VoidCallback? onDismiss;

  const OperationSuccessDialog({
    super.key,
    required this.title,
    this.subtitle,
    this.changes,
    this.isDestructive = false,
    this.buttonText = 'Done',
    this.onDismiss,
  });

  @override
  State<OperationSuccessDialog> createState() => _OperationSuccessDialogState();
}

class _OperationSuccessDialogState extends State<OperationSuccessDialog>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _checkAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    );
    _scaleAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.0, 0.6, curve: Curves.elasticOut),
    );
    _checkAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.35, 1.0, curve: Curves.easeOutCubic),
    );
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color themeColor = widget.isDestructive ? AppColors.error : AppColors.success;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Smooth animated circle with tick/checkmark (§19)
            ScaleTransition(
              scale: _scaleAnimation,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: themeColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: themeColor.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: FadeTransition(
                  opacity: _checkAnimation,
                  child: const Icon(
                    LucideIcons.check,
                    color: Colors.white,
                    size: 40,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Title
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                letterSpacing: -0.2,
              ),
            ),

            // Subtitle
            if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.subtitle!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                  height: 1.35,
                ),
              ),
            ],

            // Changed Fields Summary List (only what actually changed §6)
            if (widget.changes != null && widget.changes!.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Changes:',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...widget.changes!.map((change) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                margin: const EdgeInsets.only(top: 6, right: 8),
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: themeColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  change,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 20),

            // Action Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onDismiss?.call();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: themeColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                  elevation: 0,
                ),
                child: Text(
                  widget.buttonText,
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showOperationSuccessDialog({
  required BuildContext context,
  required String title,
  String? subtitle,
  List<String>? changes,
  bool isDestructive = false,
  String buttonText = 'Done',
  bool useRootNavigator = true,
  VoidCallback? onDismiss,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    useRootNavigator: useRootNavigator,
    builder: (ctx) => OperationSuccessDialog(
      title: title,
      subtitle: subtitle,
      changes: changes,
      isDestructive: isDestructive,
      buttonText: buttonText,
      onDismiss: onDismiss,
    ),
  );
}

Future<void> showSuccessPopup({
  required BuildContext context,
  required String title,
  String? subtitle,
  List<String>? changes,
  String buttonText = 'Done',
  bool useRootNavigator = true,
  VoidCallback? onDismiss,
}) {
  return showOperationSuccessDialog(
    context: context,
    title: title,
    subtitle: subtitle,
    changes: changes,
    isDestructive: false,
    buttonText: buttonText,
    useRootNavigator: useRootNavigator,
    onDismiss: onDismiss,
  );
}

void showGreenSuccessSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 2),
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.checkCircle2, color: Colors.white, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        duration: duration,
      ),
    );
}
