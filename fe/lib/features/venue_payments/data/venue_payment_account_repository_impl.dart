import 'package:dio/dio.dart';
import 'package:barz/core/api/api_endpoints.dart';
import 'package:barz/core/network/api_error.dart';
import 'package:barz/core/network/dio_network.dart';
import 'package:barz/features/venue_payments/domain/venue_payment_account.dart';

/// `mercadopago.com` or one of its subdomains; never a lookalike such as `evilmercadopago.com`.
bool _isMercadoPagoHost(String host) {
  final h = host.toLowerCase();
  return h == 'mercadopago.com' || h.endsWith('.mercadopago.com');
}

class VenuePaymentAccountRepositoryImpl
    implements VenuePaymentAccountRepository {
  final Dio _dio;

  VenuePaymentAccountRepositoryImpl([Dio? dio])
    : _dio = dio ?? DioNetwork.appAPI;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      final hasBody = e.response?.data is Map<String, dynamic>;
      final error = hasBody ? ApiError.fromDioException(e) : null;
      throw VenuePaymentAccountException(
        e.response?.statusCode,
        errorCode: error?.code.name,
        message: error?.message,
      );
    } on FormatException {
      throw const VenuePaymentAccountException(null);
    } on TypeError {
      throw const VenuePaymentAccountException(null);
    }
  }

  @override
  Future<VenuePaymentAccount> load(int barId) => _guard(() async {
    final res = await _dio.get(ApiEndpoints.venuePaymentAccount(barId));
    return VenuePaymentAccount.fromJson(Map<String, dynamic>.from(res.data));
  });

  @override
  Future<Uri> startConnection(int barId) => _guard(() async {
    final res = await _dio.post(ApiEndpoints.mercadoPagoConnect(barId));
    final uri = Uri.parse(res.data['authorization_url'] as String);
    // Only ever send the owner to Mercado Pago's own HTTPS pages.
    if (uri.scheme != 'https' || !_isMercadoPagoHost(uri.host)) {
      throw const FormatException('Unexpected authorization URL');
    }
    return uri;
  });

  @override
  Future<VenuePaymentAccount> disconnect(int barId) => _guard(() async {
    final res = await _dio.delete(ApiEndpoints.mercadoPagoAccount(barId));
    return VenuePaymentAccount.fromJson(Map<String, dynamic>.from(res.data));
  });
}
