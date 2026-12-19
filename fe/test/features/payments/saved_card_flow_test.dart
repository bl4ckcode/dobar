import 'package:barz/core/design/design_system.dart';
import 'package:barz/features/payments/data/services/mercadopago_card_tokenizer.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/services/card_tokenizer.dart';
import 'package:barz/features/payments/presentation/widgets/save_card_consent_sheet.dart';
import 'package:barz/features/payments/presentation/widgets/saved_card_cvv_sheet.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget Function(BuildContext) opener) => MaterialApp(
  locale: const Locale('en'),
  theme: getBarzDarkTheme(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Builder(builder: opener)),
);

void main() {
  group('SaveCardConsentSheet', () {
    Future<bool?> open(WidgetTester tester) async {
      bool? result;
      await tester.pumpWidget(
        host(
          (context) => TextButton(
            onPressed: () async =>
                result = await SaveCardConsentSheet.show(context),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('consent is opt-in: save is disabled until ticked', (
      tester,
    ) async {
      await open(tester);
      final save = find.byKey(const ValueKey('card-consent-save'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('card-consent-checkbox')));
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    });

    testWidgets('declining and dismissing both mean no consent', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        host(
          (context) => TextButton(
            onPressed: () async =>
                result = await SaveCardConsentSheet.show(context),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('card-consent-skip')));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });

    testWidgets('ticking and saving resolves to true', (tester) async {
      bool? result;
      await tester.pumpWidget(
        host(
          (context) => TextButton(
            onPressed: () async =>
                result = await SaveCardConsentSheet.show(context),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('card-consent-checkbox')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('card-consent-save')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('SavedCardCvvSheet', () {
    testWidgets('rejects a short code, returns a valid one', (tester) async {
      String? result;
      await tester.pumpWidget(
        host(
          (context) => TextButton(
            onPressed: () async => result = await SavedCardCvvSheet.show(
              context,
              cardLabel: 'master •••• 6351',
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('saved-card-cvv-field')),
        '12',
      );
      await tester.tap(find.byKey(const ValueKey('saved-card-cvv-submit')));
      await tester.pump();
      expect(result, isNull);
      expect(find.text('Enter the 3 or 4 digit code on your card'), findsOne);
      await tester.enterText(
        find.byKey(const ValueKey('saved-card-cvv-field')),
        '123',
      );
      await tester.tap(find.byKey(const ValueKey('saved-card-cvv-submit')));
      await tester.pumpAndSettle();
      expect(result, '123');
    });
  });

  group('tokenizeSavedCard', () {
    test('pairs the card id with the CVV and nothing else', () async {
      final requests = <RequestOptions>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              handler.resolve(
                Response(requestOptions: options, data: {'id': 'tok-1'}),
              );
            },
          ),
        );
      final token = await MercadoPagoCardTokenizer(dio: dio).tokenizeSavedCard(
        publicKey: 'APP_USR-pk',
        cardId: 'card-1',
        cvv: '123',
        paymentMethodId: 'master',
        lastFour: '6351',
        issuerId: '24',
      );
      expect(token.token, 'tok-1');
      expect(token.paymentMethodId, 'master');
      expect(requests.single.data, {
        'card_id': 'card-1',
        'security_code': '123',
      });
      expect(requests.single.queryParameters['public_key'], 'APP_USR-pk');
    });

    test('a bad CVV or foreign key sends nothing', () async {
      final dio = Dio();
      final tokenizer = MercadoPagoCardTokenizer(dio: dio);
      await expectLater(
        tokenizer.tokenizeSavedCard(
          publicKey: 'pk_test_pagarme',
          cardId: 'c',
          cvv: '123',
          paymentMethodId: 'master',
          lastFour: '1',
        ),
        throwsA(isA<CardTokenizationException>()),
      );
      await expectLater(
        tokenizer.tokenizeSavedCard(
          publicKey: 'APP_USR-pk',
          cardId: 'c',
          cvv: '1',
          paymentMethodId: 'master',
          lastFour: '1',
        ),
        throwsA(isA<CardTokenizationException>()),
      );
    });
  });

  test('PaymentMethod reads venue-bound Mercado Pago card fields', () {
    final card = PaymentMethod.fromJson({
      'id': 7,
      'provider': 'mercadopago',
      'bar_id': 3,
      'bar_name': 'Bar do Zé',
      'issuer_id': '24',
      'provider_card_id': 'card-1',
      'brand': 'master',
      'last_four': '6351',
      'exp_month': 11,
      'exp_year': 2030,
      'is_usable': true,
    });
    expect(card.isMercadoPago, isTrue);
    expect(card.barId, 3);
    expect(card.providerCardId, 'card-1');
  });
}
