/// Brazilian billing address attached to a saved card (C08-AC06).
class BillingAddress {
  static const maxStreet = 120;
  static const maxNumber = 20;
  static const maxComplement = 60;
  static const maxNeighborhood = 80;
  static const maxCity = 80;

  final String zipCode;
  final String street;
  final String number;
  final String? complement;
  final String neighborhood;
  final String city;
  final String state;

  const BillingAddress({
    required this.zipCode,
    required this.street,
    required this.number,
    this.complement,
    required this.neighborhood,
    required this.city,
    required this.state,
  });

  static String digitsOnly(String value) => value.replaceAll(RegExp(r'\D'), '');

  static bool isValidZip(String value) => digitsOnly(value).length == 8;

  static bool isValidState(String value) =>
      RegExp(r'^[A-Za-z]{2}$').hasMatch(value.trim());

  /// Returns null unless every required field is present and well formed.
  static BillingAddress? tryCreate({
    required String zipCode,
    required String street,
    required String number,
    String? complement,
    required String neighborhood,
    required String city,
    required String state,
  }) {
    final extra = complement?.trim();
    if (!isValidZip(zipCode) ||
        street.trim().isEmpty ||
        street.trim().length > maxStreet ||
        number.trim().isEmpty ||
        number.trim().length > maxNumber ||
        neighborhood.trim().isEmpty ||
        neighborhood.trim().length > maxNeighborhood ||
        city.trim().isEmpty ||
        city.trim().length > maxCity ||
        (extra != null && extra.length > maxComplement) ||
        !isValidState(state)) {
      return null;
    }
    return BillingAddress(
      zipCode: digitsOnly(zipCode),
      street: street.trim(),
      number: number.trim(),
      complement: extra == null || extra.isEmpty ? null : extra,
      neighborhood: neighborhood.trim(),
      city: city.trim(),
      state: state.trim().toUpperCase(),
    );
  }

  Map<String, String> toJson() => {
    'zip_code': zipCode,
    'street': street,
    'number': number,
    'complement': ?complement,
    'neighborhood': neighborhood,
    'city': city,
    'state': state,
    'country': 'BR',
  };

  /// Flat map used to hand the address from the add-card workflow to its host.
  Map<String, String> toFlatMap() => {
    for (final entry in toJson().entries) 'billing_${entry.key}': entry.value,
  };

  static BillingAddress? fromFlatMap(Map<String, String> data) {
    return tryCreate(
      zipCode: data['billing_zip_code'] ?? '',
      street: data['billing_street'] ?? '',
      number: data['billing_number'] ?? '',
      complement: data['billing_complement'],
      neighborhood: data['billing_neighborhood'] ?? '',
      city: data['billing_city'] ?? '',
      state: data['billing_state'] ?? '',
    );
  }
}
