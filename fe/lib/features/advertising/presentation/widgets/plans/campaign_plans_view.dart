import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/presentation/utils/plan_feature_labels.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'plan_controls.dart';
import 'plan_formatting.dart';

class CampaignPlansView extends StatelessWidget {
  final BusinessPlans plans;
  final PlanCycle cycle;
  final bool busy;
  final ValueChanged<PlanCycle> onCycle;
  final ValueChanged<PlanOffer> onCheckout;
  final VoidCallback onShowPro;

  const CampaignPlansView({
    super.key,
    required this.plans,
    required this.cycle,
    required this.busy,
    required this.onCycle,
    required this.onCheckout,
    required this.onShowPro,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cards = [
      for (final tier in SubscriptionTier.values)
        _TierCard(
          plans: plans,
          tier: tier,
          cycle: cycle,
          busy: busy,
          onCheckout: onCheckout,
          onShowPro: onShowPro,
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CycleSwitch(value: cycle, onChanged: onCycle),
          const SizedBox(height: BarzSpacing.lg),
          if (box.maxWidth >= 720)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: BarzSpacing.lg,
                children: [for (final card in cards) Expanded(child: card)],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: BarzSpacing.md,
                  children: [
                    for (final card in cards)
                      SizedBox(width: box.maxWidth * 0.84, child: card),
                  ],
                ),
              ),
            ),
          const SizedBox(height: BarzSpacing.lg),
          PlanCaption(l10n.plans_scope_note),
          const SizedBox(height: BarzSpacing.sm),
          PlanCaption(l10n.plans_terms),
        ],
      ),
    );
  }
}

class _TierCard extends StatelessWidget {
  final BusinessPlans plans;
  final SubscriptionTier tier;
  final PlanCycle cycle;
  final bool busy;
  final ValueChanged<PlanOffer> onCheckout;
  final VoidCallback onShowPro;

  const _TierCard({
    required this.plans,
    required this.tier,
    required this.cycle,
    required this.busy,
    required this.onCheckout,
    required this.onShowPro,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final plan = tier.plan;
    final offer = plan == null ? null : plans.offer(plan, cycle);
    final details = plans.details(tier);
    final credits = details?.credits;
    final features = [
      if (details != null) ...[
        l10n.plan_commission_rate(details.commissionPercentLabel),
        if (credits!.hasAny)
          l10n
              .plan_credits_summary(
                credits.featuredHours,
                credits.searchClicks,
                credits.mapHours,
                credits.boostImpressions,
              )
              .split(' · ')
              .where((part) => !part.startsWith(RegExp(r'0\D')))
              .join(' · '),
        ...l10n.planFeatureLabels(details.features),
      ],
    ];
    return PlanPanel(
      emphasized: plans.tier == tier,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            plan?.label ?? 'Regular',
            style: barzTextTheme.titleMedium!.copyWith(
              color: colors.labelPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: BarzSpacing.sm),
          if (offer == null) ...[
            Text(
              l10n.plans_free,
              style: barzTextTheme.displaySmall!.copyWith(
                fontWeight: FontWeight.w800,
                color: colors.labelPrimary,
              ),
            ),
            PlanCaption(l10n.plans_regular_price),
          ] else ...[
            PlanPrice(offer: offer),
            PlanCaption(l10n.planTerm(cycle)),
            if (offer.proPricing)
              PlanStatusLine(l10n.plans_pro_price, active: true)
            else if (offer.proCents != null && !plans.isPro)
              PlanLink(
                label: l10n.plans_with_pro(
                  '${planMoney(offer.proCents!)}${l10n.planSuffix(cycle)}',
                ),
                icon: LucideIcons.crown,
                onPressed: onShowPro,
              )
            else if (offer.proCents != null &&
                plans.tier == SubscriptionTier.regular)
              Padding(
                padding: const EdgeInsets.only(top: BarzSpacing.sm),
                child: PlanCaption(l10n.plans_annual_needs_pro),
              ),
          ],
          const SizedBox(height: BarzSpacing.md),
          if (offer == null)
            PlanStatusLine(
              plans.tier == tier
                  ? l10n.plans_current
                  : l10n.plans_back_to_regular,
              active: plans.tier == tier,
            )
          else
            PlanOfferAction(
              plans: plans,
              offer: offer,
              busy: busy,
              onCheckout: onCheckout,
            ),
          if (features.isNotEmpty) ...[
            Divider(height: BarzSpacing.xxl, color: planBorder(context)),
            for (final feature in features)
              Padding(
                padding: const EdgeInsets.only(bottom: BarzSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(LucideIcons.check, size: 16, color: context.goldInk),
                    const SizedBox(width: BarzSpacing.sm),
                    Expanded(
                      child: Text(
                        feature,
                        style: barzTextTheme.bodyMedium!.copyWith(
                          color: colors.labelPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
