/// How a customer pays at one venue. Mirrors `GET /bars/{bar_id}/payment-config`
/// (spec M01).
///
/// Pagar.me venues keep today's flow (saved cards, app-wide public key).
/// Mercado Pago venues tokenize each card with the venue's own public key,
/// and cards are not saved yet.
class CheckoutPaymentConfig {
  static const mercadoPago = 'mercadopago';

  final String provider;
  final bool available;
  final String? publicKey;
  final bool savedCards;

  const CheckoutPaymentConfig({
    required this.provider,
    this.available = true,
    this.publicKey,
    this.savedCards = true,
  });

  /// Today's behavior, used until the config loads or when it cannot be read.
  static const pagarme = CheckoutPaymentConfig(provider: 'pagarme');

  bool get isMercadoPago => provider == mercadoPago;

  factory CheckoutPaymentConfig.fromJson(Map<String, dynamic> json) =>
      CheckoutPaymentConfig(
        provider: json['provider'] as String? ?? 'pagarme',
        available: json['available'] != false,
        publicKey: json['public_key'] as String?,
        savedCards: json['saved_cards'] != false,
      );
}

abstract class CheckoutPaymentConfigRepository {
  Future<CheckoutPaymentConfig> load(int barId);
}
