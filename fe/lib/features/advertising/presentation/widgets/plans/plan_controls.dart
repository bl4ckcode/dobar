import 'package:barz/core/design/components/glow_button.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'plan_formatting.dart';

Color planBorder(BuildContext context) =>
    context.dobarColors.labelSecondary.withValues(alpha: 0.25);

Color planSurface(BuildContext context) => context.isDark
    ? context.dobarColors.surfaceElevated
    : context.dobarColors.surface;

class PlanPanel extends StatelessWidget {
  final Widget child;
  final bool emphasized;

  const PlanPanel({super.key, required this.child, this.emphasized = false});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(BarzSpacing.lg),
    decoration: BoxDecoration(
      color: planSurface(context),
      borderRadius: BorderRadius.circular(BarzRadii.lg),
      border: Border.all(
        color: emphasized ? context.goldInk : planBorder(context),
        width: emphasized ? 1.5 : 1,
      ),
    ),
    child: child,
  );
}

class PlanPrice extends StatelessWidget {
  final PlanOffer offer;

  const PlanPrice({super.key, required this.offer});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final suffix = l10n.planSuffix(offer.selection.cycle);
    final price = planMoney(offer.amountCents);
    final list = planMoney(offer.listCents);
    return Semantics(
      label: offer.proPricing
          ? l10n.plans_price_semantics(list, '$price$suffix')
          : '$price$suffix',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            if (offer.proPricing) ...[
              Text(
                list,
                style: barzTextTheme.titleMedium!.copyWith(
                  color: colors.labelSecondary,
                  decoration: TextDecoration.lineThrough,
                  decorationColor: colors.labelSecondary,
                ),
              ),
              const SizedBox(width: BarzSpacing.sm),
            ],
            Text(
              price,
              style: barzTextTheme.displaySmall!.copyWith(
                fontWeight: FontWeight.w800,
                color: offer.proPricing ? context.goldInk : colors.labelPrimary,
              ),
            ),
            Text(
              suffix,
              style: barzTextTheme.bodyMedium!.copyWith(
                color: colors.labelSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CycleSwitch extends StatelessWidget {
  final PlanCycle value;
  final ValueChanged<PlanCycle> onChanged;

  const CycleSwitch({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    return Container(
      padding: const EdgeInsets.all(BarzSpacing.xs),
      decoration: BoxDecoration(
        color: planSurface(context),
        borderRadius: BorderRadius.circular(BarzRadii.lg),
        border: Border.all(color: planBorder(context)),
      ),
      child: Row(
        children: [
          for (final cycle in PlanCycle.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: cycle == value,
                inMutuallyExclusiveGroup: true,
                child: Material(
                  color: cycle == value ? barzGold : Colors.transparent,
                  borderRadius: BorderRadius.circular(BarzSpacing.sm),
                  child: InkWell(
                    onTap: () => onChanged(cycle),
                    borderRadius: BorderRadius.circular(BarzSpacing.sm),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: Text(
                          l10n.planCycle(cycle),
                          style: barzTextTheme.titleSmall!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: cycle == value
                                ? barzDark
                                : colors.labelPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class PlanStatusLine extends StatelessWidget {
  final String text;
  final bool active;

  const PlanStatusLine(this.text, {super.key, this.active = false});

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          if (active) ...[
            Icon(LucideIcons.circle_check, size: 18, color: context.goldInk),
            const SizedBox(width: BarzSpacing.sm),
          ],
          Expanded(
            child: Text(
              text,
              style: barzTextTheme.bodyMedium!.copyWith(
                color: active ? colors.labelPrimary : colors.labelSecondary,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PlanOfferAction extends StatelessWidget {
  final BusinessPlans plans;
  final PlanOffer offer;
  final bool busy;
  final ValueChanged<PlanOffer> onCheckout;

  const PlanOfferAction({
    super.key,
    required this.plans,
    required this.offer,
    required this.busy,
    required this.onCheckout,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final plan = offer.selection.plan;
    final until = plan == BusinessPlan.pro
        ? plans.proUntil
        : plans.tier.plan == plan
        ? plans.tierUntil
        : null;
    if (until != null) {
      return PlanStatusLine(
        l10n.plans_active_until(planDate(context, until)),
        active: true,
      );
    }
    if (plan != BusinessPlan.pro && plans.tier != SubscriptionTier.regular) {
      return PlanStatusLine(
        plans.tier.plan == plan ? l10n.plans_current : l10n.plans_after_current,
        active: plans.tier.plan == plan,
      );
    }
    if (!plans.enabled) return PlanStatusLine(l10n.plans_disabled);
    if (!plans.canPurchase(offer)) {
      return PlanStatusLine(l10n.plans_other_pending);
    }
    return Semantics(
      button: true,
      enabled: !busy,
      child: GlowButton(
        label: plans.pending == offer.selection
            ? l10n.plans_resume
            : l10n.plans_pay,
        enabled: !busy,
        wrapLabel: true,
        onPressed: () => onCheckout(offer),
      ),
    );
  }
}

class PlanNotice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  const PlanNotice({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.dobarColors;
    return Semantics(
      liveRegion: true,
      container: true,
      child: PlanPanel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: context.goldInk),
            const SizedBox(width: BarzSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: barzTextTheme.titleSmall!.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  const SizedBox(height: BarzSpacing.xs),
                  Text(
                    body,
                    style: barzTextTheme.bodyMedium!.copyWith(
                      color: colors.labelSecondary,
                    ),
                  ),
                  if (action != null) ...[
                    const SizedBox(height: BarzSpacing.sm),
                    PlanLink(label: action!, onPressed: onAction),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PlanLink extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  const PlanLink({super.key, required this.label, this.icon, this.onPressed});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    icon: icon == null ? null : Icon(icon, size: 18),
    label: Text(label),
    style: TextButton.styleFrom(
      foregroundColor: context.goldInk,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.xs),
      alignment: Alignment.centerLeft,
      textStyle: barzTextTheme.labelLarge!.copyWith(
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class PlanCaption extends StatelessWidget {
  final String text;

  const PlanCaption(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: barzTextTheme.bodySmall!.copyWith(
      color: context.dobarColors.labelSecondary,
    ),
  );
}
