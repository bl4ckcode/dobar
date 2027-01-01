import 'package:barz/core/design/components/press_scale.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_badge.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

extension HubStyle on BuildContext {
  Color get hubBorder => dobarColors.surfaceElevated;

  Color get hubAccent =>
      isDark ? dobarColors.buttonPrimary : dobarColors.labelPrimary;

  Color get hubError => Theme.of(this).colorScheme.error;

  TextStyle hubHeading(double size) => GoogleFonts.spaceGrotesk(
    fontSize: size,
    fontWeight: FontWeight.w600,
    letterSpacing: -size * 0.025,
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
    height: 1.45,
    color: color ?? dobarColors.labelPrimary,
  );

  TextStyle hubMuted(double size) =>
      hubText(size, color: dobarColors.labelSecondary);
}

class HubCard extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Material(
      color: context.dobarColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: borderColor ?? context.hubBorder),
      ),
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

class HubPrimaryButton extends StatelessWidget {
  const HubPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.trailing,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? trailing;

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
          minimumSize: const Size(0, TouchTargets.comfortable),
          padding: const EdgeInsets.symmetric(
            horizontal: BarzSpacing.lg,
            vertical: BarzSpacing.md,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BarzRadii.lg),
          ),
          textStyle: context.hubText(14, weight: FontWeight.w700),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(child: Text(label, textAlign: TextAlign.center)),
            if (trailing != null) ...[
              const SizedBox(width: BarzSpacing.sm),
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
        side: BorderSide(color: context.hubBorder),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BarzRadii.lg),
        ),
        textStyle: context.hubText(14, weight: FontWeight.w600),
      ),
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
    style: TextButton.styleFrom(
      foregroundColor: context.dobarColors.labelPrimary,
      minimumSize: const Size(TouchTargets.minimum, TouchTargets.minimum),
      padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.xs),
      textStyle: context.hubText(13, weight: FontWeight.w600),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label)),
        if (trailing != null) ...[
          const SizedBox(width: BarzSpacing.xs),
          Icon(trailing, size: 16),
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
    padding: const EdgeInsets.only(bottom: BarzSpacing.md),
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
                child: Text(title, style: context.hubHeading(20)),
              ),
              if (subtitle != null)
                Text(subtitle!, style: context.hubMuted(13)),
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
    required this.icon,
    this.onRetry,
    this.isError = false,
  });

  final String message;
  final IconData icon;
  final VoidCallback? onRetry;
  final bool isError;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: HubCard(
      radius: BarzRadii.lg,
      borderColor: isError ? context.hubError.withValues(alpha: 0.5) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: isError
                    ? context.hubError
                    : context.dobarColors.labelSecondary,
              ),
              const SizedBox(width: BarzSpacing.sm),
              Expanded(child: Text(message, style: context.hubText(13))),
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
  const HubSkeleton({super.key, this.leadingHeight = 72});

  final double leadingHeight;

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppLocalizations.of(context)!.cart_updating,
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.4, end: 1),
      duration: orderBadgeMotion(context, 600),
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: Column(
        children: [
          for (final height in [leadingHeight, 72.0, 72.0])
            Container(
              height: height,
              margin: const EdgeInsets.only(bottom: BarzSpacing.md),
              decoration: BoxDecoration(
                color: context.hubBorder.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(BarzRadii.xl),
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
