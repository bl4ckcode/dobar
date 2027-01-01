import 'package:barz/core/design/components/glow_button.dart';
import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'plan_controls.dart';
import 'plan_formatting.dart';

class ProOfferView extends StatelessWidget {
  final BusinessPlans plans;
  final PlanCycle cycle;
  final bool busy;
  final ValueChanged<PlanCycle> onCycle;
  final ValueChanged<PlanOffer> onCheckout;

  const ProOfferView({
    super.key,
    required this.plans,
    required this.cycle,
    required this.busy,
    required this.onCycle,
    required this.onCheckout,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final offer = plans.offer(BusinessPlan.pro, cycle);
    final purchase = PlanPanel(
      emphasized: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          CycleSwitch(value: cycle, onChanged: onCycle),
          const SizedBox(height: BarzSpacing.lg),
          PlanPrice(offer: offer),
          PlanCaption(l10n.planTerm(cycle)),
          const SizedBox(height: BarzSpacing.lg),
          PlanOfferAction(
            plans: plans,
            offer: offer,
            busy: busy,
            onCheckout: onCheckout,
          ),
          const SizedBox(height: BarzSpacing.md),
          PlanCaption(l10n.plans_terms),
        ],
      ),
    );
    final benefits = ProBenefits(plans: plans);
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.plans_pro_headline,
            style: barzTextTheme.headlineSmall!.copyWith(
              color: context.dobarColors.labelPrimary,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: BarzSpacing.xl),
          if (box.maxWidth >= 720)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: benefits),
                const SizedBox(width: BarzSpacing.xxl),
                SizedBox(width: 340, child: purchase),
              ],
            )
          else ...[
            purchase,
            const SizedBox(height: BarzSpacing.xl),
            benefits,
          ],
        ],
      ),
    );
  }
}

class ProBenefits extends StatelessWidget {
  final BusinessPlans plans;

  const ProBenefits({super.key, required this.plans});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final allowances = plans.allowances;
    String pro(PlanAllowance kind) => '${allowances.proLimits[kind]}';
    final master = plans.offer(BusinessPlan.master, PlanCycle.monthly);
    final vip = plans.offer(BusinessPlan.vip, PlanCycle.monthly);
    final days = '${allowances.runDays}';
    final items = [
      (
        LucideIcons.scan_line,
        l10n.plans_pro_scans(pro(PlanAllowance.scan)),
        l10n.plans_pro_scans_body(
          '${allowances.freeLimits[PlanAllowance.scan]}',
        ),
      ),
      (
        LucideIcons.megaphone,
        l10n.plans_pro_campaigns(pro(PlanAllowance.campaign)),
        l10n.plans_pro_campaigns_body('${allowances.radiusKm}', days),
      ),
      (
        LucideIcons.map_pin,
        l10n.plans_pro_highlight(pro(PlanAllowance.highlight)),
        l10n.plans_pro_highlight_body(days),
      ),
      if (master.proCents != null && vip.proCents != null)
        (
          LucideIcons.tag,
          l10n.plans_pro_discount,
          l10n.plans_pro_discount_body(
            planMoney(master.listCents),
            planMoney(master.proCents!),
            planMoney(vip.listCents),
            planMoney(vip.proCents!),
          ),
        ),
    ];
    return Column(
      children: [
        for (final (icon, title, body) in items)
          Padding(
            padding: const EdgeInsets.only(bottom: BarzSpacing.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22, color: context.goldInk),
                const SizedBox(width: BarzSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: barzTextTheme.titleSmall!.copyWith(
                          color: colors.labelPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: BarzSpacing.xxs),
                      Text(
                        body,
                        style: barzTextTheme.bodyMedium!.copyWith(
                          color: colors.labelSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class ProMemberView extends StatelessWidget {
  final BusinessPlans plans;
  final bool busy;
  final String? message;
  final ValueChanged<String> onHighlight;

  const ProMemberView({
    super.key,
    required this.plans,
    required this.busy,
    required this.message,
    required this.onHighlight,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final allowances = plans.allowances;
    final labels = {
      PlanAllowance.scan: l10n.plans_usage_scan,
      PlanAllowance.campaign: l10n.plans_usage_campaign,
      PlanAllowance.highlight: l10n.plans_usage_highlight,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlanStatusLine(
          l10n.plans_active_until(planDate(context, plans.proUntil!)),
          active: true,
        ),
        const SizedBox(height: BarzSpacing.sm),
        PlanPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: BarzSpacing.md,
                children: [
                  Text(
                    l10n.plans_usage_title,
                    style: barzTextTheme.titleSmall!.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  PlanCaption(
                    l10n.plans_usage_resets(
                      planDate(context, allowances.resetsAt),
                    ),
                  ),
                ],
              ),
              for (final kind in PlanAllowance.values) ...[
                const SizedBox(height: BarzSpacing.lg),
                _Usage(
                  label: labels[kind]!,
                  used: allowances.used[kind]!,
                  limit: allowances.proLimits[kind]!,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: BarzSpacing.lg),
        _HighlightPanel(
          allowances: allowances,
          busy: busy,
          message: message,
          onHighlight: onHighlight,
        ),
      ],
    );
  }
}

class _Usage extends StatelessWidget {
  final String label;
  final int used;
  final int limit;

  const _Usage({required this.label, required this.used, required this.limit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    return MergeSemantics(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: barzTextTheme.bodyMedium!.copyWith(
                    color: colors.labelPrimary,
                  ),
                ),
              ),
              Text(
                l10n.plans_usage_value('$used', '$limit'),
                style: barzTextTheme.titleSmall!.copyWith(
                  color: colors.labelPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: BarzSpacing.sm),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: limit == 0 ? 0 : (used / limit).clamp(0, 1),
              minHeight: 6,
              borderRadius: BorderRadius.circular(BarzRadii.full),
              color: context.goldInk,
              backgroundColor: planBorder(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightPanel extends StatefulWidget {
  final PlanAllowances allowances;
  final bool busy;
  final String? message;
  final ValueChanged<String> onHighlight;

  const _HighlightPanel({
    required this.allowances,
    required this.busy,
    required this.message,
    required this.onHighlight,
  });

  @override
  State<_HighlightPanel> createState() => _HighlightPanelState();
}

class _HighlightPanelState extends State<_HighlightPanel> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final allowances = widget.allowances;
    final active = allowances.highlight;
    if (active != null) {
      return PlanPanel(
        child: PlanStatusLine(
          l10n.plans_highlight_active(
            l10n.planCategory(active.category),
            planDate(context, active.endsAt),
          ),
          active: true,
        ),
      );
    }
    if (allowances.remaining(PlanAllowance.highlight) == 0) {
      return PlanPanel(child: PlanStatusLine(l10n.plans_highlight_used));
    }
    final colors = context.dobarColors;
    return PlanPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.plans_highlight_pick,
            style: barzTextTheme.titleSmall!.copyWith(
              color: colors.labelPrimary,
            ),
          ),
          const SizedBox(height: BarzSpacing.md),
          Wrap(
            spacing: BarzSpacing.sm,
            runSpacing: BarzSpacing.sm,
            children: [
              for (final category in allowances.highlightCategories)
                ChoiceChip(
                  label: Text(l10n.planCategory(category)),
                  selected: _category == category,
                  onSelected: (_) => setState(() => _category = category),
                  selectedColor: barzGold,
                  backgroundColor: colors.surface,
                  checkmarkColor: barzDark,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  labelStyle: barzTextTheme.labelLarge!.copyWith(
                    color: _category == category
                        ? barzDark
                        : colors.labelPrimary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: BarzSpacing.lg),
          if (widget.message != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                widget.message!,
                style: barzTextTheme.bodyMedium!.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
            const SizedBox(height: BarzSpacing.md),
          ],
          if (_category != null)
            Semantics(
              button: true,
              enabled: !widget.busy,
              child: GlowButton(
                label: l10n.plans_highlight_cta('${allowances.runDays}'),
                enabled: !widget.busy,
                wrapLabel: true,
                onPressed: () => widget.onHighlight(_category!),
              ),
            ),
        ],
      ),
    );
  }
}
