import 'package:barz/features/advertising/domain/models/ad_subscription.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

final _brl = NumberFormat.currency(
  locale: 'pt_BR',
  symbol: 'R\$',
  decimalDigits: 0,
);

String planMoney(int cents) => _brl.format(cents / 100);

String planDate(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatCompactDate(date.toLocal());

extension BusinessPlanName on BusinessPlan {
  String get label => switch (this) {
    BusinessPlan.pro => 'Dobar Pro',
    BusinessPlan.master => 'Master',
    BusinessPlan.vip => 'VIP',
  };
}

extension SubscriptionTierPlan on SubscriptionTier {
  BusinessPlan? get plan => switch (this) {
    SubscriptionTier.regular => null,
    SubscriptionTier.master => BusinessPlan.master,
    SubscriptionTier.vip => BusinessPlan.vip,
  };
}

extension PlanCopy on AppLocalizations {
  String planCycle(PlanCycle cycle) => switch (cycle) {
    PlanCycle.monthly => plans_monthly,
    PlanCycle.annual => plans_annual,
  };

  String planSuffix(PlanCycle cycle) => switch (cycle) {
    PlanCycle.monthly => plans_per_month,
    PlanCycle.annual => plans_per_year,
  };

  String planTerm(PlanCycle cycle) => switch (cycle) {
    PlanCycle.monthly => plans_term_monthly,
    PlanCycle.annual => plans_term_annual,
  };

  String planCategory(String category) => switch (category) {
    'cachaça_cocktails' => plans_category_brazilian,
    'drinks_classicos' => plans_category_classics,
    'batidas' => plans_category_batidas,
    'cervejas' => plans_category_beers,
    'destilados' => plans_category_spirits,
    _ => category,
  };
}
