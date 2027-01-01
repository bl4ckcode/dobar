import 'package:barz/features/advertising/domain/models/rate_card.dart';
import 'package:barz/features/menu_reader/data/datasources/menu_reader_datasource.dart';
import 'package:barz/core/network/exceptions.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

RateCard _card(String tier, {int? remaining}) => RateCard.fromJson({
  'tier': tier,
  'pro_allowance': remaining == null
      ? null
      : {
          'remaining': remaining,
          'campaign_types': ['featured', 'map'],
          'radius_km': 35,
          'run_days': 7,
        },
});

void main() {
  test('Pro includes only campaign types the tier does not already allow', () {
    expect(_card('regular').includedCampaign('featured'), isNull);
    expect(_card('regular', remaining: 0).includedCampaign('map'), isNull);
    final pro = _card('regular', remaining: 2);
    for (final type in ['featured', 'map']) {
      expect(pro.includedCampaign(type)?.remaining, 2);
    }
    for (final type in [
      'search',
      'banner',
      'promo_boost',
      'push_notification',
    ]) {
      expect(pro.includedCampaign(type), isNull);
    }
    expect(pro.onlyIncludedCampaigns, isTrue);
    expect(_card('master', remaining: 2).onlyIncludedCampaigns, isFalse);
    expect(_card('master', remaining: 2).includedCampaign('featured'), isNull);
    expect(_card('master', remaining: 2).includedCampaign('map'), isNotNull);
    expect(_card('vip', remaining: 2).includedCampaign('banner'), isNull);
  });

  test('the scan limit message from the backend reaches the venue', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) => handler.reject(
            DioException(
              requestOptions: request,
              response: Response(
                requestOptions: request,
                statusCode: 409,
                data: {
                  'error_code': 'PLAN_LIMIT_REACHED',
                  'message': 'Você usou todas as leituras.',
                },
              ),
            ),
          ),
        ),
      );
    await expectLater(
      MenuReaderNetworkDatasource(
        dio: dio,
      ).extractMenuFromUrl(menuUrl: 'https://example.com', barId: 7),
      throwsA(
        isA<ServerException>()
            .having((e) => e.statusCode, 'statusCode', 409)
            .having((e) => e.message, 'message', contains('leituras')),
      ),
    );
  });
}
