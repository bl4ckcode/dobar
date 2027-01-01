import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/cart/presentation/widgets/dashed_border.dart';
import 'package:barz/features/cart/presentation/widgets/hub_primitives.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

class HubEmptyState extends StatelessWidget {
  const HubEmptyState({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    required this.onFindBars,
  });

  final String primaryLabel;
  final VoidCallback onPrimary;
  final VoidCallback onFindBars;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 60),
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: context.hubFill,
                  borderRadius: BorderRadius.circular(25),
                ),
                child: Icon(
                  LucideIcons.shopping_bag,
                  size: 35,
                  color: context.hubAccent,
                ),
              ),
            ),
            const SizedBox(height: 25),
            Semantics(
              header: true,
              child: Text(
                l10n.orders_empty,
                textAlign: TextAlign.center,
                style: context.hubHeading(25),
              ),
            ),
            const SizedBox(height: BarzSpacing.md),
            Text(
              l10n.orders_empty_subtitle,
              textAlign: TextAlign.center,
              style: context.hubMuted(13).copyWith(height: 1.7),
            ),
            const SizedBox(height: 25),
            HubPrimaryButton(label: primaryLabel, onPressed: onPrimary),
            const SizedBox(height: 10),
            HubSecondaryButton(
              label: l10n.cart_find_bars,
              onPressed: onFindBars,
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyCartPrompt extends StatelessWidget {
  const EmptyCartPrompt({super.key, required this.onOpenMenu});

  final VoidCallback? onOpenMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return DashedBorder(
      color: context.hubBorder,
      radius: BarzRadii.xl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(
              LucideIcons.shopping_bag,
              size: 22,
              color: context.dobarColors.labelSecondary,
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.cart_empty,
                    style: context
                        .hubHeading(14)
                        .copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (onOpenMenu != null)
                    HubTextLink(
                      label: l10n.checkin_browse_menu,
                      trailing: LucideIcons.arrow_right,
                      onPressed: onOpenMenu!,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
