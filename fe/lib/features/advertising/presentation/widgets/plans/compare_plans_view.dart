import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/presentation/utils/plan_feature_labels.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'plan_controls.dart';
import 'plan_formatting.dart';

const _replacedByRows = {
  'feature_everything_regular',
  'feature_everything_master',
  'feature_reduced_commission',
  'feature_lowest_commission',
  'feature_monthly_credits',
  'feature_max_credits',
};

typedef _CompareRow = ({String label, List<String?> cells});

class ComparePlansView extends StatelessWidget {
  final BusinessPlans plans;

  const ComparePlansView({super.key, required this.plans});

  List<_CompareRow> _rows(AppLocalizations l10n) {
    final allowances = plans.allowances;
    String price(BusinessPlan plan) =>
        planMoney(plans.offer(plan, PlanCycle.monthly).listCents);
    String? proPrice(BusinessPlan plan) {
      final cents = plans.offer(plan, PlanCycle.monthly).proCents;
      return cents == null ? null : planMoney(cents);
    }

    List<String?> allowance(PlanAllowance kind) {
      String? count(int value) => value == 0 ? null : '$value';
      final free = count(allowances.freeLimits[kind]!);
      return [free, count(allowances.proLimits[kind]!), free, free];
    }

    final tiers = [
      for (final tier in SubscriptionTier.values) plans.details(tier),
    ];
    final complete = tiers.every((tier) => tier != null);
    List<String?> byTier(String? Function(SubscriptionPlan) value) {
      final cells = [for (final tier in tiers) value(tier!)];
      return [cells[0], cells[0], cells[1], cells[2]];
    }

    List<String?> credit(int Function(PlanCredits) value) => byTier((tier) {
      final amount = value(tier.credits);
      return amount == 0 ? null : '$amount';
    });

    final features = <String, int>{};
    if (complete) {
      for (final (index, tier) in tiers.indexed) {
        for (final key in tier!.features) {
          if (!_replacedByRows.contains(key)) {
            features.putIfAbsent(key, () => index);
          }
        }
      }
    }
    return [
      (
        label: l10n.plans_row_price,
        cells: [
          l10n.plans_free,
          for (final plan in BusinessPlan.values) price(plan),
        ],
      ),
      (
        label: l10n.plans_row_pro_price,
        cells: [
          null,
          null,
          proPrice(BusinessPlan.master),
          proPrice(BusinessPlan.vip),
        ],
      ),
      (label: l10n.plans_row_scans, cells: allowance(PlanAllowance.scan)),
      (
        label: l10n.plans_row_campaigns('${allowances.radiusKm}'),
        cells: allowance(PlanAllowance.campaign),
      ),
      (
        label: l10n.plans_row_highlights,
        cells: allowance(PlanAllowance.highlight),
      ),
      if (complete) ...[
        (
          label: l10n.plans_row_commission,
          cells: byTier((tier) => '${tier.commissionPercentLabel}%'),
        ),
        (
          label: l10n.plans_row_featured_hours,
          cells: credit((credits) => credits.featuredHours),
        ),
        (
          label: l10n.plans_row_search_clicks,
          cells: credit((credits) => credits.searchClicks),
        ),
        (
          label: l10n.plans_row_map_hours,
          cells: credit((credits) => credits.mapHours),
        ),
        (
          label: l10n.plans_row_boost,
          cells: credit((credits) => credits.boostImpressions),
        ),
        for (final MapEntry(key: feature, value: from) in features.entries)
          (
            label: l10n.planFeatureLabel(feature),
            cells: [
              for (final index in const [0, 0, 1, 2]) index >= from ? '' : null,
            ],
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final columns = [
      l10n.plans_free,
      'Pro',
      BusinessPlan.master.label,
      BusinessPlan.vip.label,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 720;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: BarzSpacing.lg),
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    if (wide) const Spacer(flex: 2),
                    for (final (index, name) in columns.indexed)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: BarzSpacing.md,
                          ),
                          child: Text(
                            name,
                            textAlign: TextAlign.center,
                            style: barzTextTheme.titleSmall!.copyWith(
                              color: index == 1
                                  ? context.goldInk
                                  : context.dobarColors.labelPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: planBorder(context)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  BarzSpacing.lg,
                  0,
                  BarzSpacing.lg,
                  BarzSpacing.xl,
                ),
                children: [
                  for (final row in _rows(l10n))
                    _Row(row: row, columns: columns, wide: wide),
                  const SizedBox(height: BarzSpacing.lg),
                  PlanCaption(l10n.plans_scope_note),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  final _CompareRow row;
  final List<String> columns;
  final bool wide;

  const _Row({required this.row, required this.columns, required this.wide});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.dobarColors;
    final label = Text(
      row.label,
      style: barzTextTheme.bodyMedium!.copyWith(
        color: wide ? colors.labelPrimary : colors.labelSecondary,
      ),
    );
    final cells = [
      for (final cell in row.cells)
        Expanded(
          child: Center(
            child: switch (cell) {
              null => Icon(
                LucideIcons.minus,
                size: 16,
                color: colors.labelSecondary,
              ),
              '' => Icon(LucideIcons.check, size: 18, color: context.goldInk),
              _ => FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  cell,
                  style: barzTextTheme.titleSmall!.copyWith(
                    color: colors.labelPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            },
          ),
        ),
    ];
    final spoken = [
      for (final (index, cell) in row.cells.indexed)
        '${columns[index]}: ${switch (cell) {
          null => l10n.plans_not_included,
          '' => l10n.plans_included,
          _ => cell,
        }}',
    ].join(', ');
    return Semantics(
      label: '${row.label}. $spoken',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: BarzSpacing.md),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: planBorder(context))),
        ),
        child: wide
            ? Row(
                children: [
                  Expanded(flex: 2, child: label),
                  ...cells,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: BarzSpacing.sm),
                  Row(children: cells),
                ],
              ),
      ),
    );
  }
}
