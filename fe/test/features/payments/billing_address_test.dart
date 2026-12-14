import 'package:barz/features/payments/domain/models/billing_address.dart';
import 'package:flutter_test/flutter_test.dart';

BillingAddress? _make({
  String zip = '30160-011',
  String street = 'Rua da Bahia',
  String number = '100',
  String? complement = 'Sala 2',
  String neighborhood = 'Centro',
  String city = 'Belo Horizonte',
  String state = 'mg',
}) => BillingAddress.tryCreate(
  zipCode: zip,
  street: street,
  number: number,
  complement: complement,
  neighborhood: neighborhood,
  city: city,
  state: state,
);

void main() {
  test('normalizes CEP digits and UF', () {
    final address = _make()!;
    expect(address.zipCode, '30160011');
    expect(address.state, 'MG');
    expect(address.toJson()['country'], 'BR');
  });

  test('rejects incomplete or malformed addresses', () {
    expect(_make(zip: '123'), isNull);
    expect(_make(street: ' '), isNull);
    expect(_make(number: ''), isNull);
    expect(_make(neighborhood: ''), isNull);
    expect(_make(city: ''), isNull);
    expect(_make(state: 'M'), isNull);
    expect(_make(state: 'M1'), isNull);
  });

  test('rejects values over the backend length limits', () {
    expect(_make(street: 'a' * 121), isNull);
    expect(_make(number: '1' * 21), isNull);
    expect(_make(complement: 'a' * 61), isNull);
    expect(_make(neighborhood: 'a' * 81), isNull);
    expect(_make(city: 'a' * 81), isNull);
    expect(_make(street: 'a' * 120), isNotNull);
  });

  test('complement is optional and omitted from json when blank', () {
    expect(
      _make(complement: '  ')!.toJson().containsKey('complement'),
      isFalse,
    );
    expect(_make()!.toJson()['complement'], 'Sala 2');
  });

  test('flat map round trips through the add-card workflow handoff', () {
    final original = _make()!;
    final restored = BillingAddress.fromFlatMap(original.toFlatMap())!;
    expect(restored.toJson(), original.toJson());
  });

  test('missing billing data in the handoff yields no address', () {
    expect(BillingAddress.fromFlatMap({'token': 'token_x'}), isNull);
  });
}
