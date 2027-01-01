import 'package:barz/core/design/components/press_scale.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/presentation/widgets/hub_motion.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

extension HubStyle on BuildContext {
  Color get hubBorder => dobarColors.surfaceElevated;

  Color get hubAccent =>
      isDark ? dobarColors.buttonPrimary : dobarColors.labelPrimary;

  Color get hubFill => isDark
      ? dobarColors.surfaceElevated
      : Color.lerp(dobarColors.surface, dobarColors.surfaceElevated, 0.3)!;

  bool get hubCompact => MediaQuery.sizeOf(this).width <= 420;

  bool get hubNarrow => MediaQuery.sizeOf(this).width <= 350;

  bool get hubWide => MediaQuery.sizeOf(this).width >= 700;

  bool get hubLargeText => MediaQuery.textScalerOf(this).scale(1) > 1.3;

  double get hubGutter => hubCompact ? 18 : 24;

  Color get hubError => Theme.of(this).colorScheme.error;

  TextStyle hubHeading(double size, {double spacing = 0}) =>
      GoogleFonts.spaceGrotesk(
        fontSize: size,
        fontWeight: FontWeight.w600,
        letterSpacing: spacing,
        height: 1.2,
        color: dobarColors.labelPrimary,
      );

  TextStyle hubText(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w400,
  }) => GoogleFonts.inter(
    fontSize: size,
    fontWeight: weight,
    height: 1.5,
    color: color ?? dobarColors.labelPrimary,
  );

  TextStyle hubMuted(double size) =>
      hubText(size, color: dobarColors.labelSecondary);

  WidgetStateProperty<BorderSide> hubSide([Color? color]) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: dobarColors.buttonPrimary, width: 2)
            : color == null
            ? BorderSide.none
            : BorderSide(color: color),
      );
}

class HubCard extends StatefulWidget {
  const HubCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(BarzSpacing.lg),
    this.radius = BarzRadii.xl,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  State<HubCard> createState() => _HubCardState();
}

class _HubCardState extends State<HubCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: widget.padding, child: widget.child);
    final rest = widget.borderColor ?? context.hubBorder;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _hovered || _focused ? 1 : 0),
      duration: orderBadgeMotion(context, 300),
      builder: (context, emphasis, child) => Material(
        color: context.dobarColors.surface,
        clipBehavior: Clip.antiAlias,
        animationDuration: Duration.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.radius),
          side: BorderSide(
            color: Color.lerp(
              rest,
              context.dobarColors.buttonPrimary,
              emphasis,
            )!,
          ),
        ),
        child: child,
      ),
      child: widget.onTap == null
          ? content
          : InkWell(
              onTap: widget.onTap,
              onHover: (hovered) => setState(() => _hovered = hovered),
              onFocusChange: (focused) => setState(() => _focused = focused),
              child: content,
            ),
    );
  }
}

class HubIconButton extends StatelessWidget {
  const HubIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 20,
    this.outlined = false,
    this.hoverColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final bool outlined;
  final Color? hoverColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: size),
      style: ButtonStyle(
        fixedSize: const WidgetStatePropertyAll(
          Size.square(TouchTargets.minimum),
        ),
        minimumSize: const WidgetStatePropertyAll(
          Size.square(TouchTargets.minimum),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: context.hubSide(outlined ? context.hubBorder : null),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered)
              ? context.hubFill
              : Colors.transparent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered)
              ? hoverColor ?? colors.labelPrimary
              : colors.labelSecondary,
        ),
      ),
    );
  }
}

class HubPrimaryButton extends StatelessWidget {
  const HubPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.trailing,
    this.fontSize = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? trailing;
  final double fontSize;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return PressScale(
      enabled: onPressed != null,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: colors.buttonPrimary,
          foregroundColor: colors.buttonOnPrimary,
          disabledBackgroundColor: colors.buttonPrimary.withValues(alpha: 0.45),
          disabledForegroundColor: colors.buttonOnPrimary.withValues(
            alpha: 0.7,
          ),
          overlayColor: Colors.white,
          minimumSize: const Size(0, TouchTargets.comfortable),
          padding: padding,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BarzRadii.lg),
          ),
          textStyle: context.hubText(fontSize, weight: FontWeight.w700),
        ).copyWith(side: context.hubSide()),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(child: Text(label, textAlign: TextAlign.center)),
            if (trailing != null) ...[
              const SizedBox(width: 10),
              Icon(trailing, size: 18),
            ],
          ],
        ),
      ),
    );
  }
}

class HubSecondaryButton extends StatelessWidget {
  const HubSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => PressScale(
    child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: context.dobarColors.labelPrimary,
        minimumSize: const Size(0, TouchTargets.comfortable),
        padding: const EdgeInsets.all(BarzSpacing.md),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BarzRadii.lg),
        ),
        textStyle: context.hubText(12, weight: FontWeight.w600),
      ).copyWith(side: context.hubSide(context.hubBorder)),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}

class HubTextLink extends StatelessWidget {
  const HubTextLink({
    super.key,
    required this.label,
    required this.onPressed,
    this.trailing,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? trailing;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style:
        TextButton.styleFrom(
          foregroundColor: context.dobarColors.labelPrimary,
          minimumSize: const Size(TouchTargets.minimum, TouchTargets.minimum),
          padding: EdgeInsets.zero,
          overlayColor: Colors.transparent,
        ).copyWith(
          side: context.hubSide(),
          textStyle: WidgetStateProperty.resolveWith(
            (states) => context
                .hubText(11, weight: FontWeight.w600)
                .copyWith(
                  decoration: states.contains(WidgetState.hovered)
                      ? TextDecoration.underline
                      : null,
                ),
          ),
        ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label)),
        if (trailing != null) ...[
          const SizedBox(width: 5),
          Icon(trailing, size: 14),
        ],
      ],
    ),
  );
}

class HubSectionHeading extends StatelessWidget {
  const HubSectionHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 15),
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: BarzSpacing.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: context.hubHeading(18, spacing: -0.3),
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(subtitle!, style: context.hubMuted(11)),
                ),
            ],
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

class HubNotice extends StatelessWidget {
  const HubNotice({
    super.key,
    required this.message,
    this.icon,
    this.onRetry,
    this.isError = false,
  });

  final String message;
  final IconData? icon;
  final VoidCallback? onRetry;
  final bool isError;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: HubCard(
      radius: BarzRadii.lg,
      borderColor: isError ? context.hubError.withValues(alpha: 0.4) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: context.dobarColors.labelSecondary),
                const SizedBox(width: BarzSpacing.sm),
              ],
              Expanded(
                child: Text(
                  message,
                  style: isError ? context.hubText(12) : context.hubMuted(12),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            HubTextLink(
              label: AppLocalizations.of(context)!.retry,
              onPressed: onRetry!,
            ),
        ],
      ),
    ),
  );
}

class HubSkeleton extends StatelessWidget {
  const HubSkeleton({super.key, this.leadingHeight = 65});

  final double leadingHeight;

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppLocalizations.of(context)!.cart_updating,
    child: HubPulse(
      child: Column(
        spacing: 12,
        children: [
          for (final height in [leadingHeight, 65.0, 65.0])
            Container(
              height: height,
              decoration: BoxDecoration(
                color: context.hubFill,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
        ],
      ),
    ),
  );
}

TextSpan emphasize(String text, Iterable<String> names, TextStyle strong) {
  final spans = <TextSpan>[];
  var cursor = 0;
  for (final name in names) {
    final start = name.isEmpty ? -1 : text.indexOf(name, cursor);
    if (start < 0) continue;
    spans
      ..add(TextSpan(text: text.substring(cursor, start)))
      ..add(TextSpan(text: name, style: strong));
    cursor = start + name.length;
  }
  spans.add(TextSpan(text: text.substring(cursor)));
  return TextSpan(children: spans);
}
