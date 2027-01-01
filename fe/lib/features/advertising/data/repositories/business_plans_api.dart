import 'package:dio/dio.dart';
import '../../domain/models/ad_subscription.dart';
import '../../domain/models/business_plans.dart';
import '../../domain/repositories/business_plans_repository.dart';

class BusinessPlansApi implements BusinessPlansRepository {
  final Dio dio;
  BusinessPlansApi(this.dio);

  Future<Map<String, dynamic>> _request(
    int barId,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final response = await dio.request<Map<String, dynamic>>(
        '/advertising/business-plans$path',
        queryParameters: {'bar_id': barId},
        data: body,
        options: Options(method: body == null ? 'GET' : 'POST'),
      );
      return response.data!;
    } on DioException catch (error) {
      throw switch (error.response?.statusCode) {
        401 || 403 => PlanFailure.forbidden,
        409 => PlanFailure.conflict,
        400 || 422 => PlanFailure.invalid,
        _ => PlanFailure.unavailable,
      };
    }
  }

  static PlanSelection _selection(String plan, String cycle) => (
    plan: BusinessPlan.values.byName(plan),
    cycle: PlanCycle.values.byName(cycle),
  );

  static DateTime? _date(Object? value) =>
      value == null ? null : DateTime.parse(value as String);

  static Map<PlanAllowance, int> _counts(Map<String, dynamic> data) => {
    for (final kind in PlanAllowance.values) kind: data[kind.name] as int? ?? 0,
  };

  static PlanAllowances _allowances(Map<String, dynamic> data) {
    final highlight = data['highlight'];
    return PlanAllowances(
      resetsAt: DateTime.parse(data['resets_at']),
      used: _counts(data['used']),
      freeLimits: _counts(data['limits']['free']),
      proLimits: _counts(data['limits']['pro']),
      radiusKm: data['radius_km'],
      runDays: data['run_days'],
      highlightCategories: List.unmodifiable(
        (data['highlight_categories'] as List).cast<String>(),
      ),
      highlight: highlight == null
          ? null
          : (
              category: highlight['category'] as String,
              endsAt: DateTime.parse(highlight['ends_at']),
            ),
    );
  }

  Future<List<SubscriptionPlan>> _tiers() async {
    try {
      final response = await dio.get<Map<String, dynamic>>(
        '/advertising/plans',
        queryParameters: {'region_code': 'BR'},
      );
      return PlansResponse.fromJson(response.data!).plans;
    } on DioException {
      return const [];
    }
  }

  @override
  Future<BusinessPlans> load(int barId) async {
    final pendingTiers = _tiers();
    final data = await _request(barId, '');
    final tiers = await pendingTiers;
    return BusinessPlans(
      enabled: data['enabled'],
      proUntil: _date(data['pro_until']),
      tier: SubscriptionTier.values.byName(data['tier']),
      tierUntil: _date(data['tier_until']),
      pending: data['pending'] == true
          ? _selection(data['pending_plan'], data['pending_cycle'])
          : null,
      lastStatus: data['last_status'],
      offers: List.unmodifiable([
        for (final item in data['offers'])
          PlanOffer(
            _selection(item['plan'], item['cycle']),
            item['amount_cents'],
            item['list_cents'],
            proCents: item['pro_cents'],
          ),
      ]),
      allowances: _allowances(data['allowances']),
      tiers: tiers,
    );
  }

  @override
  Future<Uri> checkout(int barId, PlanOffer offer) async {
    final data = await _request(
      barId,
      '/checkout',
      body: {
        'plan': offer.selection.plan.name,
        'cycle': offer.selection.cycle.name,
        'pro_pricing': offer.proPricing,
      },
    );
    final url = Uri.parse(data['checkout_url']);
    if (url.scheme != 'https' ||
        !const {
          'www.mercadopago.com.br',
          'sandbox.mercadopago.com.br',
        }.contains(url.authority)) {
      throw PlanFailure.unavailable;
    }
    return url;
  }

  @override
  Future<void> createHighlight(int barId, String category) =>
      _request(barId, '/highlight', body: {'category': category});
}
