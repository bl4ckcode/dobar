import 'package:barz/features/advertising/data/repositories/business_plans_api.dart';
import 'package:barz/features/advertising/domain/models/business_plans.dart';
import 'package:barz/features/advertising/domain/repositories/business_plans_repository.dart';
import 'package:barz/features/advertising/presentation/bloc/business_plans_cubit.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late BusinessPlansCubit cubit;
  late List<RequestOptions> requests;
  late Map<String, dynamic> catalog;
  late String url;
  late int status;

  setUp(() {
    requests = [];
    status = 200;
    url = 'https://www.mercadopago.com.br/checkout/v1/redirect';
    catalog = {
      'enabled': true,
      'tier': 'regular',
      'pro_until': '2027-02-01T00:00:00Z',
      'pending': false,
      'allowances': {
        'plan': 'pro',
        'resets_at': '2027-02-01T00:00:00Z',
        'used': {'scan': 3, 'campaign': 1, 'highlight': 0},
        'limits': {
          'free': {'scan': 2, 'campaign': 0, 'highlight': 0},
          'pro': {'scan': 10, 'campaign': 2, 'highlight': 1},
        },
        'radius_km': 35,
        'run_days': 7,
        'highlight_categories': ['cervejas'],
        'highlight': null,
      },
      'offers': [
        {
          'plan': 'master',
          'cycle': 'annual',
          'pro_cents': 238800,
          'list_cents': 298800,
          'amount_cents': 238800,
        },
        {
          'plan': 'pro',
          'cycle': 'monthly',
          'list_cents': 4900,
          'amount_cents': 4900,
        },
      ],
    };
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.path != '/advertising/plans') requests.add(request);
          if (status != 200) {
            handler.reject(
              DioException(
                requestOptions: request,
                response: Response(requestOptions: request, statusCode: status),
              ),
            );
            return;
          }
          final data = switch (request.path) {
            '/advertising/business-plans' => catalog,
            '/advertising/business-plans/highlight' => catalog['allowances'],
            '/advertising/plans' => {
              'region_code': 'BR',
              'currency': 'BRL',
              'plans': <Map<String, dynamic>>[],
            },
            '/advertising/business-plans/checkout' => {'checkout_url': url},
            _ => throw StateError(request.path),
          };
          handler.resolve(Response(requestOptions: request, data: data));
        },
      ),
    );
    cubit = BusinessPlansCubit(BusinessPlansApi(dio), 42);
  });
  tearDown(() => cubit.close());

  test(
    'Pro with Regular sees its allowances and buys discounted Master once',
    () async {
      await cubit.refresh();
      final plans = cubit.state.plans!;
      expect(plans.canPurchase(plans.offers.last), isFalse);
      expect(plans.allowances.remaining(PlanAllowance.scan), 7);
      expect(plans.allowances.remaining(PlanAllowance.campaign), 1);
      final offer = plans.offers.first;
      expect(offer.selection.cycle, PlanCycle.annual);
      expect(offer.amountCents, 238800);
      expect(offer.proCents, 238800);
      final first = cubit.checkout(offer);
      expect(await cubit.checkout(offer), isNull);
      expect((await first).toString(), url);
      expect(requests, hasLength(2));
      expect(requests.every((r) => r.queryParameters['bar_id'] == 42), isTrue);
      expect(requests.last.method, 'POST');
      expect(requests.last.data, {
        'plan': 'master',
        'cycle': 'annual',
        'pro_pricing': true,
      });
      expect(cubit.state.plans, isNull);
    },
  );

  test(
    'pending checkout restricts selection and return refresh controls access',
    () async {
      catalog.addAll({
        'pending': true,
        'pending_plan': 'pro',
        'pending_cycle': 'monthly',
        'pro_until': null,
      });
      await cubit.refresh();
      await cubit.createHighlight('cervejas');
      final plans = cubit.state.plans!;
      expect(plans.canPurchase(plans.offers.first), isFalse);
      expect(plans.canPurchase(plans.offers.last), isTrue);
      expect(requests, hasLength(1));
      catalog.addAll({
        'pending': false,
        'last_status': 'approved',
        'pro_until': '2027-02-01T00:00:00Z',
      });
      await cubit.refresh();
      expect(cubit.state.plans!.proUntil, isNotNull);
      expect(await cubit.checkout(plans.offers.last), isNull);
    },
  );

  test(
    'price change, authorization loss and invalid redirect fail closed',
    () async {
      await cubit.refresh();
      status = 409;
      expect(await cubit.checkout(cubit.state.plans!.offers.first), isNull);
      expect(cubit.state.failure, PlanFailure.conflict);
      status = 403;
      await cubit.refresh();
      expect(cubit.state.failure, PlanFailure.forbidden);
      status = 200;
      await cubit.refresh();
      url = 'https://www.mercadopago.com.br.invalid/';
      expect(await cubit.checkout(cubit.state.plans!.offers.first), isNull);
      expect(cubit.state.failure, PlanFailure.unavailable);
    },
  );

  test('highlight refreshes usage and keeps the plans when refused', () async {
    await cubit.refresh();
    (catalog['allowances'] as Map)['highlight'] = {
      'category': 'cervejas',
      'ends_at': '2027-01-08T00:00:00Z',
    };
    await cubit.createHighlight('cervejas');
    expect(requests[1].data, {'category': 'cervejas'});
    expect(cubit.state.plans!.allowances.highlight!.category, 'cervejas');
    for (final (code, failure) in [
      (400, PlanFailure.invalid),
      (409, PlanFailure.conflict),
    ]) {
      status = code;
      await cubit.createHighlight('cervejas');
      expect(cubit.state.failure, failure);
      expect(cubit.state.plans, isNotNull);
    }
  });
}
