import 'package:barz/features/payments/data/services/mercadopago_card_tokenizer.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/services/card_tokenizer.dart';
import 'package:barz/features/payments/presentation/widgets/add_new_card_workflow.dart';
import 'package:barz/features/venue_payments/domain/checkout_payment_config.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final nextYear = DateTime.now().year + 1;
  final card = CardDetails(
    number: '5031 4332 1540 6351',
    holderName: 'APRO',
    expMonth: 11,
    expYear: nextYear,
    cvv: '123',
  );

  group('MercadoPagoCardTokenizer', () {
    late List<RequestOptions> requests;
    late List<Map<String, dynamic>> methods;

    Dio fakeDio() {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              final data = options.path.endsWith('/payment_methods/search')
                  ? {'results': methods}
                  : {'id': 'mp-card-token', 'last_four_digits': '6351'};
              handler.resolve(Response(requestOptions: options, data: data));
            },
          ),
        );
      addTearDown(dio.close);
      return dio;
    }

    setUp(() {
      requests = [];
      methods = [
        {
          'id': 'debmaster',
          'payment_type_id': 'debit_card',
          'status': 'active',
          'issuer': {'id': 24},
        },
        {
          'id': 'master',
          'payment_type_id': 'credit_card',
          'status': 'active',
          'issuer': {'id': 25},
        },
      ];
    });

    test('a key that is not a Mercado Pago public key sends nothing', () async {
      await expectLater(
        MercadoPagoCardTokenizer(dio: fakeDio()).tokenize(
          publicKey: 'pk_test_pagarme',
          card: card,
          documentNumber: '191.000.000-00',
        ),
        throwsA(
          isA<CardTokenizationException>().having(
            (e) => e.unavailable,
            'unavailable',
            isTrue,
          ),
        ),
      );
      expect(requests, isEmpty);
    });

    test('tokenizes with the venue key and returns brand and issuer', () async {
      final token = await MercadoPagoCardTokenizer(dio: fakeDio()).tokenize(
        publicKey: 'TEST-venue-key',
        card: card,
        documentNumber: '191.000.000-00',
      );
      expect(token.token, 'mp-card-token');
      expect(token.paymentMethodId, 'master');
      expect(token.issuerId, '25');
      expect(token.lastFour, '6351');

      final search = requests.first;
      expect(search.uri.host, 'api.mercadopago.com');
      expect(search.uri.queryParameters, {
        'public_key': 'TEST-venue-key',
        'bins': '50314332',
      });

      final create = requests.last;
      expect(create.method, 'POST');
      expect(create.uri.path, '/v1/card_tokens');
      expect(create.uri.queryParameters, {'public_key': 'TEST-venue-key'});
      expect(create.headers.containsKey('Authorization'), isFalse);
      expect(create.data, {
        'card_number': '5031433215406351',
        'expiration_month': 11,
        'expiration_year': nextYear,
        'security_code': '123',
        'cardholder': {
          'name': 'APRO',
          'identification': {'type': 'CPF', 'number': '19100000000'},
        },
      });
    });

    test('an unsupported card stops before creating a token', () async {
      methods = [
        {'id': 'pix', 'payment_type_id': 'bank_transfer'},
      ];
      await expectLater(
        MercadoPagoCardTokenizer(dio: fakeDio()).tokenize(
          publicKey: 'APP_USR-venue-key',
          card: card,
          documentNumber: '19100000000',
        ),
        throwsA(
          isA<CardTokenizationException>().having(
            (e) => e.unsupportedCard,
            'unsupportedCard',
            isTrue,
          ),
        ),
      );
      expect(requests, hasLength(1));
    });

    test('card details never appear in their string form', () {
      expect(card.toString(), isNot(contains('6351')));
      expect(card.toString(), isNot(contains('123')));
    });
  });

  test('Mercado Pago card request carries the provider fields', () {
    final json = PaymentRequest(
      orderId: 7,
      barId: 3,
      amount: 25,
      paymentType: PaymentType.credit,
      cardToken: 'mp-card-token',
      providerMethodId: 'master',
      issuerId: '25',
    ).toJson();
    expect(json['payment_method'], {
      'type': 'card',
      'token': 'mp-card-token',
      'provider_method_id': 'master',
      'issuer_id': '25',
      'installments': 1,
    });
  });

  test('payment config parses both providers', () {
    final mp = CheckoutPaymentConfig.fromJson({
      'provider': 'mercadopago',
      'available': true,
      'public_key': 'APP_USR-x',
      'saved_cards': false,
    });
    expect(mp.isMercadoPago, isTrue);
    expect(mp.publicKey, 'APP_USR-x');
    expect(mp.savedCards, isFalse);
    final pagarme = CheckoutPaymentConfig.fromJson({'provider': 'pagarme'});
    expect(pagarme.isMercadoPago, isFalse);
    expect(pagarme.available, isTrue);
  });

  testWidgets('venue tokenizer is used and the billing step is skipped', (
    tester,
  ) async {
    CardDetails? tokenized;
    Map<String, String>? completed;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AddNewCardWorkflow(
              isDark: false,
              onClose: () {},
              collectBillingAddress: false,
              tokenizeCard: (details) async {
                tokenized = details;
                return {'token': 'mp-card-token'};
              },
              onComplete: (data) => completed = data,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> next() async {
      await tester.ensureVisible(find.byType(ElevatedButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField).first, '5031433215406351');
    await next();
    final yy = (nextYear % 100).toString().padLeft(2, '0');
    await tester.enterText(find.byType(TextField).at(0), '11$yy');
    await tester.enterText(find.byType(TextField).at(1), '123');
    await next();
    await tester.enterText(find.byType(TextField).first, 'APRO');
    await next();
    // Straight to confirm: no billing address for one-off Mercado Pago cards.
    expect(find.byKey(const ValueKey('billing')), findsNothing);
    expect(find.byKey(const ValueKey('confirm')), findsOneWidget);
    await next();

    expect(tokenized?.number, '5031433215406351');
    expect(tokenized?.expYear, nextYear);
    expect(completed?['token'], 'mp-card-token');
    expect(completed?['last4'], '6351');
    expect(completed?.keys.any((k) => k.startsWith('billing')), isFalse);
  });
}
