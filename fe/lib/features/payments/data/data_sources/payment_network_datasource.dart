import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:barz/core/api/api_endpoints.dart';
import 'package:barz/core/network/exceptions.dart';
import 'package:barz/core/utils/idempotency.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/models/transaction.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';
import 'package:dio/dio.dart';

abstract class PaymentDatasource {
  Future<List<PaymentMethod>> getPaymentMethods();
  Future<PaymentMethod> addPaymentMethod(
    PaymentMethod method,
    String? cardToken,
  );
  Future<PaymentMethod> setDefaultPaymentMethod(int methodId);
  Future<bool> removePaymentMethod(int methodId);
  Future<List<PaymentMethod>> getSavedCards();
  Future<PaymentMethod> addSavedCard({
    required String cardToken,
    required String lastFour,
    required String brand,
    required int expMonth,
    required int expYear,
    bool isDefault = false,
    BillingAddress? billingAddress,
  });
  Future<PaymentMethod> addMercadoPagoCard({
    required int barId,
    required String cardToken,
    required String consentVersion,
  });
  Future<bool> deleteSavedCard(int cardId);
  Future<Transaction> processPayment(
    PaymentRequest request, {
    String? idempotencyKey,
  });
  Future<PixPaymentResponse> initiatePixPayment(
    PaymentRequest request, {
    String? idempotencyKey,
  });
  Future<PixPaymentResponse> generateStandalonePix({
    required int barId,
    required double amount,
    String? description,
    String? payerName,
    String? payerDocument,
    int expiresIn,
  });
  Future<Transaction> checkPaymentStatus(String transactionId);
  Future<void> simulatePaymentApproval(String paymentId);
  Future<List<Transaction>> getTransactionHistory({int? limit, int? offset});
  Future<Transaction> refundTransaction(
    int transactionId, {
    double? amount,
    String? idempotencyKey,
  });
  Future<Transaction> topUpWallet(
    double amount,
    PaymentType paymentType, {
    int? paymentMethodId,
    String? idempotencyKey,
  });
}

class PaymentNetworkDatasource implements PaymentDatasource {
  final Dio dio;

  PaymentNetworkDatasource({required this.dio});

  @override
  Future<List<PaymentMethod>> getPaymentMethods() async {
    try {
      final response = await dio.get(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentMethods}',
      );
      return (response.data as List)
          .map((json) => PaymentMethod.fromJson(json))
          .toList();
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to get payment methods',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PaymentMethod> addPaymentMethod(
    PaymentMethod method,
    String? cardToken,
  ) async {
    try {
      final data = method.toJson();
      if (cardToken != null) data['card_token'] = cardToken;
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentMethods}',
        data: data,
      );
      return PaymentMethod.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to add payment method',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PaymentMethod> setDefaultPaymentMethod(int methodId) async {
    try {
      final response = await dio.put(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentMethods}/$methodId/default',
      );
      return PaymentMethod.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to set default payment method',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<bool> removePaymentMethod(int methodId) async {
    try {
      await dio.delete(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentMethods}/$methodId',
      );
      return true;
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to remove payment method',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<List<PaymentMethod>> getSavedCards() async {
    try {
      final response = await dio.get(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.savedCards}',
      );
      return (response.data as List)
          .map((json) => PaymentMethod.fromJson(json))
          .toList();
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to get saved cards',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PaymentMethod> addSavedCard({
    required String cardToken,
    required String lastFour,
    required String brand,
    required int expMonth,
    required int expYear,
    bool isDefault = false,
    BillingAddress? billingAddress,
  }) async {
    try {
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.savedCards}',
        data: {
          'card_token': cardToken,
          'last_four': lastFour,
          'brand': brand,
          'exp_month': expMonth,
          'exp_year': expYear,
          'is_default': isDefault,
          if (billingAddress != null)
            'billing_address': billingAddress.toJson(),
        },
      );
      return PaymentMethod.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to add card',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PaymentMethod> addMercadoPagoCard({
    required int barId,
    required String cardToken,
    required String consentVersion,
  }) async {
    try {
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.savedMercadoPagoCards}',
        data: {
          'bar_id': barId,
          'card_token': cardToken,
          'consent_version': consentVersion,
        },
      );
      return PaymentMethod.fromJson(response.data);
    } on DioException catch (e) {
      final data = e.response?.data;
      final body = data is Map ? data : const {};
      final details = body['details'];
      throw ServerException(
        (body['message'] ?? body['detail'] ?? 'Failed to add card').toString(),
        e.response?.statusCode,
        details: {
          if (details is Map) ...Map<String, dynamic>.from(details),
          if (body['error_code'] != null) 'error_code': body['error_code'],
        },
      );
    }
  }

  @override
  Future<bool> deleteSavedCard(int cardId) async {
    try {
      await dio.delete(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.savedCard(cardId)}',
      );
      return true;
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to delete card',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<Transaction> processPayment(
    PaymentRequest request, {
    String? idempotencyKey,
  }) async {
    try {
      final key =
          idempotencyKey ??
          request.idempotencyKey ??
          IdempotencyKey.forPayment(request.orderId);
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentsV2Charge}',
        data: request.toJson(),
        options: Options(headers: {'X-Idempotency-Key': key}),
      );
      return Transaction.fromJson({
        ...Map<String, dynamic>.from(response.data),
        'order_id': request.orderId,
      });
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['message'] ??
            e.response?.data?['detail'] ??
            'Failed to process payment',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PixPaymentResponse> initiatePixPayment(
    PaymentRequest request, {
    String? idempotencyKey,
  }) async {
    try {
      final key =
          idempotencyKey ??
          request.idempotencyKey ??
          IdempotencyKey.forPayment(request.orderId);
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentsV2Charge}',
        data: request.toJson(),
        options: Options(headers: {'X-Idempotency-Key': key}),
      );
      if (const {
        'failed',
        'declined',
        'error',
      }.contains(response.data['status'])) {
        throw ServerException('Payment declined', 402);
      }
      return PixPaymentResponse.fromJson({
        ...Map<String, dynamic>.from(response.data),
        'order_id': request.orderId,
      });
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['message'] ??
            e.response?.data?['detail'] ??
            'Failed to initiate PIX payment',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<PixPaymentResponse> generateStandalonePix({
    required int barId,
    required double amount,
    String? description,
    String? payerName,
    String? payerDocument,
    int expiresIn = 3600,
  }) async {
    try {
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.pixGenerate}',
        data: {
          'bar_id': barId,
          'amount': amount,
          'description': description,
          'payer_name': payerName,
          'payer_document': payerDocument,
          'expires_in': expiresIn,
        },
      );
      return PixPaymentResponse.fromJson({
        'payment_id': response.data['pix_id'],
        'pix_qr_code': response.data['brcode'],
        'pix_copia_e_cola': response.data['brcode'],
        'pix_expires_at': response.data['expires_at'],
        'amount': amount,
      });
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to generate standalone PIX',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<void> simulatePaymentApproval(String paymentId) async {
    try {
      await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentsV2Charge.replaceFirst('/charge', '')}/${Uri.encodeComponent(paymentId)}/simulate-approval',
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      final message = data is Map ? data['message'] : null;
      throw ServerException(
        message is String ? message : '',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<Transaction> checkPaymentStatus(String transactionId) async {
    try {
      final response = await dio.get(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.paymentsV2Charge.replaceFirst('/charge', '')}/${Uri.encodeComponent(transactionId)}',
      );
      return Transaction.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to check payment status',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<List<Transaction>> getTransactionHistory({
    int? limit,
    int? offset,
  }) async {
    try {
      final queryParams = <String, dynamic>{};
      if (limit != null) queryParams['limit'] = limit;
      if (offset != null) queryParams['offset'] = offset;
      final response = await dio.get(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.transactions}',
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      return (response.data as List)
          .map((json) => Transaction.fromJson(json))
          .toList();
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to get transaction history',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<Transaction> refundTransaction(
    int transactionId, {
    double? amount,
    String? idempotencyKey,
  }) async {
    try {
      final key =
          idempotencyKey ?? IdempotencyKey.forOrder(transactionId, 'refund');
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.payments}/$transactionId/refund',
        data: amount != null ? {'amount': amount} : null,
        options: Options(headers: {'X-Idempotency-Key': key}),
      );
      return Transaction.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to refund transaction',
        e.response?.statusCode,
      );
    }
  }

  @override
  Future<Transaction> topUpWallet(
    double amount,
    PaymentType paymentType, {
    int? paymentMethodId,
    String? idempotencyKey,
  }) async {
    try {
      final key = idempotencyKey ?? IdempotencyKey.generate();
      final response = await dio.post(
        '${ApiEndpoints.baseUrl}${ApiEndpoints.walletTopUp}',
        data: {
          'amount': amount,
          'payment_type': paymentType.name,
          'payment_method_id': ?paymentMethodId,
        },
        options: Options(headers: {'X-Idempotency-Key': key}),
      );
      return Transaction.fromJson(response.data);
    } on DioException catch (e) {
      throw ServerException(
        e.response?.data?['detail'] ?? 'Failed to top up wallet',
        e.response?.statusCode,
      );
    }
  }
}
