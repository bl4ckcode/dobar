import 'package:dio/dio.dart';
import '../../domain/services/card_tokenizer.dart';

/// A one-use Mercado Pago card token plus what the charge needs alongside it.
class MercadoPagoCardToken {
  final String token;

  /// Mercado Pago's card brand id (`visa`, `master`, `elo`, ...).
  final String paymentMethodId;
  final String? issuerId;
  final String lastFour;

  const MercadoPagoCardToken({
    required this.token,
    required this.paymentMethodId,
    required this.lastFour,
    this.issuerId,
  });
}

/// Tokenizes a card straight from the app to Mercado Pago with the *venue's*
/// public key (Split 1:1: the card is charged with the venue's account), the
/// same calls Mercado Pago's own JS SDK makes. Card data never reaches Dobar's
/// servers and is never logged. Spec: M01.
///
/// Mercado Pago does not keep the CVV, so every payment needs a new token.
class MercadoPagoCardTokenizer {
  static const _api = 'https://api.mercadopago.com';
  static const _cardTypes = ['credit_card', 'debit_card'];

  final Dio _dio;

  MercadoPagoCardTokenizer({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  Future<MercadoPagoCardToken> tokenize({
    required String publicKey,
    required CardDetails card,
    required String documentNumber,
  }) async {
    if (!publicKey.startsWith('APP_USR-') && !publicKey.startsWith('TEST-')) {
      throw const CardTokenizationException(unavailable: true);
    }
    final number = card.number.replaceAll(RegExp(r'\D'), '');
    final document = documentNumber.replaceAll(RegExp(r'\D'), '');
    if (!card.isUnexpired || number.length < 13 || document.isEmpty) {
      throw const CardTokenizationException();
    }
    try {
      final method = await _paymentMethod(publicKey, number);
      final response = await _dio.post<Map<String, dynamic>>(
        '$_api/v1/card_tokens',
        queryParameters: {'public_key': publicKey},
        options: Options(contentType: Headers.jsonContentType),
        data: {
          'card_number': number,
          'expiration_month': card.expMonth,
          'expiration_year': card.expYear,
          'security_code': card.cvv,
          'cardholder': {
            'name': card.holderName.trim(),
            'identification': {
              'type': document.length > 11 ? 'CNPJ' : 'CPF',
              'number': document,
            },
          },
        },
      );
      final token = response.data?['id'];
      if (token is! String || token.isEmpty) {
        throw const CardTokenizationException();
      }
      final issuer = (method['issuer'] as Map?)?['id'];
      return MercadoPagoCardToken(
        token: token,
        paymentMethodId: method['id'] as String,
        issuerId: issuer?.toString(),
        lastFour: number.substring(number.length - 4),
      );
    } on DioException {
      throw const CardTokenizationException();
    } on TypeError {
      throw const CardTokenizationException();
    }
  }

  /// A one-use token for a card already saved at this venue: Mercado Pago pairs
  /// its card id with the CVV typed now, since it never stores the CVV.
  Future<MercadoPagoCardToken> tokenizeSavedCard({
    required String publicKey,
    required String cardId,
    required String cvv,
    required String paymentMethodId,
    required String lastFour,
    String? issuerId,
  }) async {
    if (!publicKey.startsWith('APP_USR-') && !publicKey.startsWith('TEST-')) {
      throw const CardTokenizationException(unavailable: true);
    }
    final code = cvv.replaceAll(RegExp(r'\D'), '');
    if (cardId.isEmpty || code.length < 3 || code.length > 4) {
      throw const CardTokenizationException();
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$_api/v1/card_tokens',
        queryParameters: {'public_key': publicKey},
        options: Options(contentType: Headers.jsonContentType),
        data: {'card_id': cardId, 'security_code': code},
      );
      final token = response.data?['id'];
      if (token is! String || token.isEmpty) {
        throw const CardTokenizationException();
      }
      return MercadoPagoCardToken(
        token: token,
        paymentMethodId: paymentMethodId,
        issuerId: issuerId,
        lastFour: lastFour,
      );
    } on DioException {
      throw const CardTokenizationException();
    }
  }

  /// Brand and issuer from the card's BIN; credit preferred over debit.
  Future<Map<String, dynamic>> _paymentMethod(
    String publicKey,
    String number,
  ) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '$_api/v1/payment_methods/search',
      queryParameters: {
        'public_key': publicKey,
        'bins': number.substring(0, number.length >= 16 ? 8 : 6),
      },
    );
    final results = (response.data?['results'] as List? ?? const [])
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .where((m) => _cardTypes.contains(m['payment_type_id']))
        .where((m) => m['status'] == null || m['status'] == 'active')
        .toList();
    for (final type in _cardTypes) {
      final match = results.where((m) => m['payment_type_id'] == type);
      if (match.isNotEmpty && match.first['id'] is String) return match.first;
    }
    throw const CardTokenizationException(unsupportedCard: true);
  }
}
