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
    final compact = context.hubCompact;
    final size = context.hubNarrow
        ? 25.0
        : compact
        ? 27.0
        : 30.0;
    return Padding(
      padding: EdgeInsets.only(
        top: compact
            ? 24
            : context.hubWide
            ? 50
            : 30,
        bottom: 25,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HubToolbar(onRefresh: onRefresh),
          SizedBox(height: compact ? 26 : 31),
          Row(
            children: [
              if (onBack != null)
                Transform.translate(
                  offset: const Offset(-10, 0),
                  child: HubIconButton(
                    icon: LucideIcons.arrow_left,
                    size: 22,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: onBack,
                  ),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: context.hubHeading(size, spacing: -1.2),
                  ),
                ),
              ),
            ],
          ),
          if (subtitle != null) ...[const SizedBox(height: 14), subtitle!],
        ],
      ),
    );
  }
}

class HubToolbar extends StatelessWidget {
  const HubToolbar({super.key, this.onRefresh});

  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      children: [
        const _Wordmark(),
        if (!context.hubNarrow) ...[
          const SizedBox(width: 15),
          SizedBox(
            width: 1,
            height: 15,
            child: ColoredBox(color: context.hubBorder),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  '${l10n.cart_section_title} & ${l10n.cart_orders_title}'
                      .toUpperCase(),
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: context.hubMuted(10).copyWith(letterSpacing: 1.4),
                ),
              ),
            ),
          ),
        ] else
          const Spacer(),
        if (onRefresh != null) ...[
          HubIconButton(
            icon: LucideIcons.refresh_cw,
            size: 18,
            tooltip: l10n.cart_refresh,
            onPressed: onRefresh,
          ),
          const SizedBox(width: 5),
        ],
        HubIconButton(
          icon: context.isDark ? LucideIcons.sun : LucideIcons.moon,
          size: 19,
          outlined: true,
          tooltip: l10n.order_toggle_theme,
          onPressed: () => context.read<ThemeCubit>().toggleTheme(),
        ),
      ],
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    TextStyle brand(double size, double spacing) => context
        .hubHeading(size, spacing: spacing)
        .copyWith(fontWeight: FontWeight.w700, height: 1);
    return ExcludeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('dobar', textScaler: TextScaler.noScaling, style: brand(31, -2)),
          const SizedBox(width: 3),
          Text('®', textScaler: TextScaler.noScaling, style: brand(10, 0)),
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
        Icon(LucideIcons.map_pin, size: 15, color: context.hubAccent),
        const SizedBox(width: 7),
        Expanded(
          child: Text.rich(
            emphasize(text, [
              checkin.barName,
            ], context.hubText(12, weight: FontWeight.w500)),
            style: context.hubMuted(12),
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
