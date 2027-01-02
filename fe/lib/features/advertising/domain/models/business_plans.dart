import 'ad_subscription.dart';

enum BusinessPlan { pro, master, vip }

enum PlanCycle { monthly, annual }

enum PlanAllowance { scan, campaign, highlight }

typedef PlanSelection = ({BusinessPlan plan, PlanCycle cycle});
typedef ActiveHighlight = ({String category, DateTime endsAt});

class PlanOffer {
  final PlanSelection selection;
  final int amountCents;
  final int listCents;
  final int? proCents;

  const PlanOffer(
    this.selection,
    this.amountCents,
    this.listCents, {
    this.proCents,
  });

  bool get proPricing => amountCents < listCents;
}

class PlanAllowances {
  final DateTime resetsAt;
  final Map<PlanAllowance, int> used;
  final Map<PlanAllowance, int> freeLimits;
  final Map<PlanAllowance, int> proLimits;
  final int radiusKm;
  final int runDays;
  final List<String> highlightCategories;
  final ActiveHighlight? highlight;

  const PlanAllowances({
    required this.resetsAt,
    required this.used,
    required this.freeLimits,
    required this.proLimits,
    required this.radiusKm,
    required this.runDays,
    required this.highlightCategories,
    required this.highlight,
  });

  int remaining(PlanAllowance kind) =>
      (proLimits[kind]! - used[kind]!).clamp(0, proLimits[kind]!);
}

class BusinessPlans {
  final bool enabled;
  final DateTime? proUntil;
  final SubscriptionTier tier;
  final DateTime? tierUntil;
  final PlanSelection? pending;
  final String? lastStatus;
  final List<PlanOffer> offers;
  final PlanAllowances allowances;
  final List<SubscriptionPlan> tiers;

  const BusinessPlans({
    required this.enabled,
    required this.proUntil,
    required this.tier,
    required this.tierUntil,
    required this.pending,
    required this.lastStatus,
    required this.offers,
    required this.allowances,
    required this.tiers,
  });

  bool get isPro => proUntil != null;

  PlanOffer offer(BusinessPlan plan, PlanCycle cycle) =>
      offers.firstWhere((o) => o.selection == (plan: plan, cycle: cycle));

  SubscriptionPlan? details(SubscriptionTier tier) =>
      tiers.where((plan) => plan.tier == tier).firstOrNull;

  bool canPurchase(PlanOffer offer) {
    if (!enabled || !offers.contains(offer)) return false;
    if (pending != null && pending != offer.selection) return false;
    return offer.selection.plan == BusinessPlan.pro
        ? !isPro
        : tier == SubscriptionTier.regular;
  }
}
