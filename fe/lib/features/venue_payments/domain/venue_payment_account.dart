/// A venue's own Mercado Pago account (Split 1:1). Spec: M01.
///
/// Mirrors `GET /bars/{bar_id}/payment-account`. The backend never returns the
/// credential itself, only its state.
enum VenuePaymentAccountStatus {
  connected,
  needsReconnection,
  disconnected,
  notConnected;

  static VenuePaymentAccountStatus parse(String? value) => switch (value) {
    'connected' => connected,
    'needs_reconnection' => needsReconnection,
    'disconnected' => disconnected,
    _ => notConnected,
  };
}

class VenuePaymentAccount {
  final String provider;
  final VenuePaymentAccountStatus status;
  final bool purchasesEnabled;
  final String? sellerUserId;
  final bool liveMode;
  final DateTime? connectedAt;
  final DateTime? expiresAt;

  const VenuePaymentAccount({
    this.provider = 'mercadopago',
    required this.status,
    this.purchasesEnabled = false,
    this.sellerUserId,
    this.liveMode = false,
    this.connectedAt,
    this.expiresAt,
  });

  bool get isConnected => status == VenuePaymentAccountStatus.connected;

  factory VenuePaymentAccount.fromJson(Map<String, dynamic> json) =>
      VenuePaymentAccount(
        provider: json['provider'] as String? ?? 'mercadopago',
        status: VenuePaymentAccountStatus.parse(json['status'] as String?),
        purchasesEnabled: json['purchases_enabled'] == true,
        sellerUserId: json['seller_user_id'] as String?,
        liveMode: json['live_mode'] == true,
        connectedAt: _date(json['connected_at']),
        expiresAt: _date(json['expires_at']),
      );

  static DateTime? _date(Object? value) {
    if (value is! String || value.isEmpty) return null;
    // BE datetimes are naive UTC.
    final hasOffset = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(value);
    return DateTime.tryParse(hasOffset ? value : '${value}Z');
  }
}

/// Failure talking to the payment-account endpoints. [status] is the HTTP
/// status when there was a response (403: not allowed, 503: unavailable).
class VenuePaymentAccountException implements Exception {
  final int? status;

  /// Canonical backend `error_code` and localized `message`, when the response had a body.
  final String? errorCode;
  final String? message;
  const VenuePaymentAccountException(
    this.status, {
    this.errorCode,
    this.message,
  });
}

abstract class VenuePaymentAccountRepository {
  Future<VenuePaymentAccount> load(int barId);

  /// Mercado Pago authorization URL to open in the browser (owner only).
  Future<Uri> startConnection(int barId);

  Future<VenuePaymentAccount> disconnect(int barId);
}
