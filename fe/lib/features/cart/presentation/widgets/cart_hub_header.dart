import 'package:barz/core/design/design_system.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class CartHubHeader extends StatelessWidget {
  const CartHubHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.onRefresh,
  });

  final String title;
  final Widget? subtitle;
  final VoidCallback? onBack;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final showCaption = MediaQuery.sizeOf(context).width > 420;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: BarzSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Text(
                  'dobar',
                  textScaler: TextScaler.noScaling,
                  style: context
                      .hubHeading(30)
                      .copyWith(fontWeight: FontWeight.w700, letterSpacing: -2),
                ),
              ),
              if (showCaption) ...[
                Container(
                  width: 1,
                  height: 16,
                  margin: const EdgeInsets.symmetric(
                    horizontal: BarzSpacing.lg,
                  ),
                  color: context.hubBorder,
                ),
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      l10n.cart_hub_title.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.hubMuted(11).copyWith(letterSpacing: 1.4),
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              if (onRefresh != null)
                IconButton(
                  tooltip: l10n.cart_refresh,
                  onPressed: onRefresh,
                  color: colors.labelSecondary,
                  icon: const Icon(LucideIcons.refresh_cw, size: 18),
                ),
              IconButton(
                tooltip: l10n.order_toggle_theme,
                onPressed: () => context.read<ThemeCubit>().toggleTheme(),
                color: colors.labelSecondary,
                style: IconButton.styleFrom(
                  side: BorderSide(color: context.hubBorder),
                ),
                icon: Icon(
                  context.isDark ? LucideIcons.sun : LucideIcons.moon,
                  size: 19,
                ),
              ),
            ],
          ),
          const SizedBox(height: BarzSpacing.xl),
          Row(
            children: [
              if (onBack != null)
                BackButton(
                  onPressed: onBack,
                  color: colors.labelPrimary,
                  style: IconButton.styleFrom(
                    padding: EdgeInsets.zero,
                    alignment: AlignmentDirectional.centerStart,
                  ),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: context.hubHeading(28)),
                ),
              ),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: BarzSpacing.md),
            subtitle!,
          ],
        ],
      ),
    );
  }
}

class CheckinContextLine extends StatelessWidget {
  const CheckinContextLine({super.key, required this.checkin});

  final CheckinModel checkin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final table = checkin.tableNumber?.trim() ?? '';
    final text = [
      l10n.cart_checkin_at(checkin.barName),
      if (table.isNotEmpty) l10n.checkin_active_table(table),
    ].join(' · ');
    return Row(
      children: [
        Icon(LucideIcons.map_pin, size: 16, color: context.hubAccent),
        const SizedBox(width: BarzSpacing.sm),
        Expanded(
          child: Text.rich(
            emphasize(text, [
              checkin.barName,
            ], context.hubText(13, weight: FontWeight.w500)),
            style: context.hubMuted(13),
          ),
        ),
        const SizedBox(width: BarzSpacing.sm),
        const DecoratedBox(
          decoration: BoxDecoration(color: pixGreen, shape: BoxShape.circle),
          child: SizedBox.square(dimension: 6),
        ),
      ],
    );
  }
}
