import 'package:dio/dio.dart';
import 'package:barz/core/api/api_endpoints.dart';
import 'package:barz/core/network/dio_network.dart';
import 'package:barz/features/venue_payments/domain/checkout_payment_config.dart';

class CheckoutPaymentConfigRepositoryImpl
    implements CheckoutPaymentConfigRepository {
  final Dio _dio;

  CheckoutPaymentConfigRepositoryImpl([Dio? dio])
    : _dio = dio ?? DioNetwork.appAPI;

  @override
  Future<CheckoutPaymentConfig> load(int barId) async {
    final res = await _dio.get(ApiEndpoints.checkoutPaymentConfig(barId));
    return CheckoutPaymentConfig.fromJson(Map<String, dynamic>.from(res.data));
  }
}
