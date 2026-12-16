abstract class CardTokenizer {
  Future<String> tokenize({
    required String number,
    required String holderName,
    required int expMonth,
    required int expYear,
    required String cvv,
  });
}

/// Card details typed into the add-card form. Held only in memory until
/// they are tokenized with the provider; never sent to Dobar or logged.
class CardDetails {
  final String number;
  final String holderName;
  final int expMonth;
  final int expYear;
  final String cvv;

  const CardDetails({
    required this.number,
    required this.holderName,
    required this.expMonth,
    required this.expYear,
    required this.cvv,
  });

  bool get isUnexpired {
    final now = DateTime.now();
    return expMonth >= 1 &&
        expMonth <= 12 &&
        (expYear > now.year || (expYear == now.year && expMonth >= now.month));
  }

  @override
  String toString() => 'CardDetails(<redacted>)';
}

class CardTokenizationException implements Exception {
  final bool unavailable;

  /// The provider does not accept this card's brand or type.
  final bool unsupportedCard;
  const CardTokenizationException({
    this.unavailable = false,
    this.unsupportedCard = false,
  });
}
