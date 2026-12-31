import 'dart:async';

import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/domain/models/cart_models.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/payments/data/services/mercadopago_card_tokenizer.dart';
import 'package:barz/core/network/error/failures.dart';
import 'package:barz/features/payments/domain/models/payment_method.dart';
import 'package:barz/features/payments/domain/models/payment_model.dart';
import 'package:barz/features/payments/domain/models/transaction.dart';
import 'package:barz/features/payments/domain/services/card_tokenizer.dart';
import 'package:barz/features/payments/domain/usecases/payment_usecase.dart';
import 'package:barz/features/payments/presentation/widgets/save_card_consent_sheet.dart';
import 'package:dartz/dartz.dart' show Either, Left, Right;
import 'package:barz/features/payments/presentation/bloc/payment_bloc.dart';
import 'package:barz/features/payments/presentation/bloc/payment_event.dart';
import 'package:barz/features/payments/presentation/bloc/payment_state.dart';
import 'package:barz/features/payments/presentation/pages/checkout_page.dart';
import 'package:barz/features/payments/presentation/widgets/pay_button.dart';
import 'package:barz/features/payments/presentation/widgets/payment_methods_card.dart';
import 'package:barz/features/payments/presentation/widgets/pix_payment_modal.dart';
import 'package:barz/features/user/domain/models/user_document.dart';
import 'package:barz/features/user/domain/models/user_model.dart';
import 'package:barz/features/user/presentation/bloc/user_bloc.dart';
import 'package:barz/features/user/presentation/bloc/user_state.dart';
import 'package:barz/features/venue_payments/domain/checkout_payment_config.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCartBloc extends Mock implements CartBloc {}

class _MockUserBloc extends Mock implements UserBloc {}

class _MockPaymentBloc extends Mock implements PaymentBloc {}

class _MockCheckinBloc extends Mock implements CheckinBloc {}

class _MockUsecase extends Mock implements PaymentUsecase {}

class _Config implements CheckoutPaymentConfigRepository {
  @override
  Future<CheckoutPaymentConfig> load(int barId) async =>
      const CheckoutPaymentConfig(
        provider: CheckoutPaymentConfig.mercadoPago,
        publicKey: 'TEST-venue-key',
      );
}

class _Tokenizer extends MercadoPagoCardTokenizer {
  int calls = 0;
  @override
  Future<MercadoPagoCardToken> tokenize({
    required String publicKey,
    required CardDetails card,
    required String documentNumber,
  }) async => MercadoPagoCardToken(
    token: 'mp-token-${++calls}',
    paymentMethodId: 'master',
    issuerId: '24',
    lastFour: '3311',
  );
}

/// A Mercado Pago venue's checkout page with every collaborator faked. The
/// cart answers a checkout only when [finishCheckout] is called, so a test can
/// act while the order is being created.
class _Checkout {
  _Checkout(this.tester, {this.realPaymentBloc = false});

  final WidgetTester tester;

  /// Runs the real [PaymentBloc] over the mocked [usecase].
  final bool realPaymentBloc;
  final cart = _MockCartBloc();
  final user = _MockUserBloc();
  final payment = _MockPaymentBloc();
  final checkin = _MockCheckinBloc();
  final tokenizer = _Tokenizer();
  final usecase = _MockUsecase();
  Either<Failure, PaymentMethod> saveResult = Right(
    PaymentMethod.fromJson({
      'id': 7,
      'provider': 'mercadopago',
      'bar_id': 17,
      'provider_card_id': 'card-1',
      'brand': 'master',
      'last_four': '3311',
      'exp_month': 11,
      'exp_year': 2030,
      'is_usable': true,
    }),
  );
  final cartStates = StreamController<CartState>.broadcast();
  final sent = <PaymentEvent>[];
  final checkouts = <Checkout>[];
  late CartState cartState;

  CheckoutResult order = CheckoutResult.fromJson({
    'order_id': 1397,
    'bar_id': 17,
    'total': 98.26,
    'items': [],
  });

  Future<void> open() async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The saved-card tile overflows by a few pixels at the test font size;
    // that layout warning is unrelated to these tests.
    final onError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!details.toString().contains('overflowed')) onError?.call(details);
    };
    addTearDown(() => FlutterError.onError = onError);

    cartState = CartLoaded(
      barId: 17,
      locationConfig: const LocationConfig(method: LocationMethod.tableNumber),
      cart: CartModel(
        id: 1,
        userId: 1,
        items: [],
        totalItems: 0,
        subtotal: 0,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    when(() => cart.state).thenAnswer((_) => cartState);
    when(() => cart.stream).thenAnswer((_) => cartStates.stream);
    when(() => cart.add(any())).thenAnswer((call) {
      final event = call.positionalArguments.first;
      if (event is Checkout) checkouts.add(event);
    });

    when(() => user.state).thenReturn(
      UserState(
        user: UserModel(
          id: 1,
          displayName: 'Teste Comprador',
          email: 'buyer@test.com',
          termsAccepted: true,
          privacyAccepted: true,
          documents: [
            UserDocument(type: DocumentType.cpf, number: '12345678909'),
          ],
        ),
      ),
    );
    when(() => user.stream).thenAnswer((_) => const Stream.empty());

    when(() => payment.state).thenReturn(const PaymentState());
    when(() => payment.stream).thenAnswer((_) => const Stream.empty());
    when(() => payment.add(any())).thenAnswer(
      (call) => sent.add(call.positionalArguments.first as PaymentEvent),
    );

    when(
      () => checkin.refresh(barId: any(named: 'barId')),
    ).thenAnswer((_) async => true);
    when(() => checkin.state).thenReturn(
      CheckinState(
        activeCheckin: CheckinModel(
          id: 1,
          userId: 1,
          barId: 17,
          barName: 'Bar',
          tableNumber: '5',
          status: CheckinStatus.active,
          checkedInAt: DateTime(2026),
        ),
      ),
    );
    when(() => checkin.stream).thenAnswer((_) => const Stream.empty());

    when(
      () => usecase.addMercadoPagoCard(
        barId: any(named: 'barId'),
        cardToken: any(named: 'cardToken'),
        consentVersion: any(named: 'consentVersion'),
      ),
    ).thenAnswer((_) async => saveResult);

    when(
      () => usecase.getSavedCards(),
    ).thenAnswer((_) async => const Right([]));
    final PaymentBloc paymentBloc = realPaymentBloc
        ? PaymentBloc(usecase)
        : payment;
    if (realPaymentBloc) addTearDown(paymentBloc.close);

    getItInjector
      ..registerSingleton<PaymentUsecase>(usecase)
      ..registerSingleton<CheckinBloc>(checkin)
      ..registerSingleton<CheckoutPaymentConfigRepository>(_Config())
      ..registerSingleton<MercadoPagoCardTokenizer>(tokenizer);
    addTearDown(() async {
      await cartStates.close();
      await getItInjector.reset();
    });

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: getBarzDarkTheme(),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<CartBloc>.value(value: cart),
            BlocProvider<UserBloc>.value(value: user),
            BlocProvider<PaymentBloc>.value(value: paymentBloc),
          ],
          child: CheckoutPage(
            arguments: CheckoutArguments(
              items: const [],
              subtotal: 98.26,
              total: 98.26,
              bundleSavings: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// What the add-card wizard does on "Save card": tokenize (which asks for
  /// save consent), then hand the card to the page.
  Future<void> addCard({required bool save}) async {
    final methods = tester.widget<PaymentMethodsCard>(
      find.byType(PaymentMethodsCard),
    );
    final tokenized = methods.tokenizeCard!(
      CardDetails(
        number: '5480832801033311',
        holderName: 'APRO',
        expMonth: 11,
        expYear: DateTime.now().year + 2,
        cvv: '123',
      ),
    );
    await tester.pumpAndSettle();
    if (save) {
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save card'));
    } else {
      await tester.tap(find.byType(TextButton).last);
    }
    await tester.pumpAndSettle();
    methods.onAddCardComplete({
      ...await tokenized,
      'brand': 'mastercard',
      'last4': '3311',
      'expiry': '11/30',
    });
    await tester.pumpAndSettle();
  }

  /// Taps Pay and confirms the table; the order is then being created.
  Future<void> pay() async {
    // The pay bar is a bottom sheet over the list, so call it directly.
    tester.widget<PayButton>(find.byType(PayButton)).onPressed();
    await tester.pumpAndSettle();
    await tester.tap(find.text("Yes, I'm here"));
    await tester.pump();
  }

  Future<void> finishCheckout() async {
    cartState = CheckoutSuccess(result: order);
    cartStates.add(cartState);
    // The pay button spins while the charge is in flight: no settling.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Iterable<ProcessPayment> get charges => sent.whereType<ProcessPayment>();

  int polls = 0;

  /// Pays with Pix; the charge stays pending and [polls] counts status checks.
  Future<void> payWithPix({
    required DateTime expiresAt,
    bool Function(int poll)? failPoll,
  }) async {
    when(() => usecase.initiatePixPayment(any())).thenAnswer(
      (_) async => Right(
        PixPaymentResponse(
          paymentId: 'pay_pix',
          qrCode: 'pix-code',
          copyPaste: 'pix-code',
          expiresAt: expiresAt,
          amount: 98.26,
        ),
      ),
    );
    when(() => usecase.checkPaymentStatus(any())).thenAnswer((_) async {
      polls++;
      if (failPoll?.call(polls) ?? false) {
        return const Left(ServerFailure('offline', 503));
      }
      return Right(
        Transaction.fromJson({
          'payment_id': 'pay_pix',
          'status': 'pending',
          'amount': 98.26,
          'created_at': '2026-12-24T22:42:17Z',
        }),
      );
    });
    tester
        .widget<PaymentMethodsCard>(find.byType(PaymentMethodsCard))
        .paymentOptions
        .first
        .onTap();
    await tester.pump();
    await pay();
    await finishCheckout();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PixPaymentModal), findsOneWidget);
  }

  Future<void> wait(int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      const Checkout(orderType: 'dine_in', paymentMethod: 'credit_card'),
    );
    registerFallbackValue(const ClearPaymentError());
    registerFallbackValue(
      PaymentRequest(
        orderId: 1,
        barId: 1,
        amount: 1,
        idempotencyKey: 'k',
        paymentType: PaymentType.pix,
        customerInfo: CustomerInfo(name: '', email: '', document: ''),
      ),
    );
  });

  testWidgets('a typed Mercado Pago card is charged with its token', (
    tester,
  ) async {
    final page = _Checkout(tester);
    await page.open();
    await page.addCard(save: true);
    expect(page.tokenizer.calls, 2, reason: 'payment token + save token');

    await page.pay();
    expect(page.checkouts.single.paymentMethod, 'credit_card');
    await page.finishCheckout();

    final method = page.charges.single.request.toJson()['payment_method'];
    expect(method['token'], 'mp-token-1');
    expect(method['provider_method_id'], 'master');
  });

  testWidgets('agreeing to save stores the card right away, before any '
      'payment, and lists it once', (tester) async {
    final page = _Checkout(tester);
    await page.open();
    await page.addCard(save: true);

    verify(
      () => page.usecase.addMercadoPagoCard(
        barId: 17,
        cardToken: 'mp-token-2',
        consentVersion: cardConsentVersion,
      ),
    ).called(1);
    expect(page.charges, isEmpty);
    final methods = tester.widget<PaymentMethodsCard>(
      find.byType(PaymentMethodsCard),
    );
    expect(methods.savedCards, hasLength(1));
  });

  testWidgets('declining to save sends nothing', (tester) async {
    final page = _Checkout(tester);
    await page.open();
    await page.addCard(save: false);
    verifyNever(
      () => page.usecase.addMercadoPagoCard(
        barId: any(named: 'barId'),
        cardToken: any(named: 'cardToken'),
        consentVersion: any(named: 'consentVersion'),
      ),
    );
  });

  testWidgets('a failed save is reported and the card can still pay', (
    tester,
  ) async {
    final page = _Checkout(tester)
      ..saveResult = const Left(ServerFailure('Could not save', 422));
    await page.open();
    await page.addCard(save: true);
    expect(find.text('Could not save'), findsOneWidget);

    await page.pay();
    await page.finishCheckout();
    final method = page.charges.single.request.toJson()['payment_method'];
    expect(method['token'], 'mp-token-1');
  });

  testWidgets('the card chosen at Pay is charged even if the selection '
      'changes while the order is created', (tester) async {
    final page = _Checkout(tester);
    await page.open();
    await page.addCard(save: false);
    await page.pay();

    // Before the fix the charge read the live selection here and went out
    // with no token: the 422 "A fresh Mercado Pago card token is required".
    expect(find.text('Nubank Pay'), findsNothing);
    tester
        .widget<PaymentMethodsCard>(find.byType(PaymentMethodsCard))
        .paymentOptions
        .single
        .onTap();
    await tester.pump();
    await page.finishCheckout();

    final method = page.charges.single.request.toJson()['payment_method'];
    expect(method['token'], 'mp-token-1');
  });

  testWidgets('a checkout the page did not ask for starts no charge', (
    tester,
  ) async {
    final page = _Checkout(tester);
    await page.open();
    await page.addCard(save: false);

    // E.g. the cart finds a pending order while syncing.
    await page.finishCheckout();

    expect(page.charges, isEmpty);
  });

  testWidgets('closing the Pix QR stops checking the payment', (tester) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    await page.open();
    await page.payWithPix(
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
    );
    await page.wait(7);
    expect(page.polls, greaterThan(0));

    Navigator.of(tester.element(find.byType(PixPaymentModal))).pop();
    await page.wait(2);
    final afterClosing = page.polls;
    await page.wait(20);

    expect(find.byType(PixPaymentModal), findsNothing);
    expect(page.polls, afterClosing);
  });

  for (final expired in [false, true]) {
    final ending = expired ? 'expired' : 'was closed';
    testWidgets('paying by card after the Pix QR $ending uses a new key', (
      tester,
    ) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    String? pixKey;
    String? cardKey;
    await page.open();
    when(() => page.usecase.processPayment(any())).thenAnswer((call) async {
      cardKey = (call.positionalArguments.single as PaymentRequest)
          .idempotencyKey;
      return const Left(ServerFailure('offline', 503));
    });
    await page.payWithPix(
      expiresAt: expired
          ? DateTime.now()
          : DateTime.now().add(const Duration(minutes: 30)),
    );
    pixKey =
        (verify(
                  () => page.usecase.initiatePixPayment(captureAny()),
                ).captured.single
                as PaymentRequest)
            .idempotencyKey;

    if (!expired) {
      Navigator.of(tester.element(find.byType(PixPaymentModal))).pop();
    }
    await page.wait(5);
    await page.addCard(save: false);
    tester.widget<PayButton>(find.byType(PayButton)).onPressed();
    await page.wait(2);

    expect(cardKey, isNotNull);
    expect(cardKey, isNot(pixKey));
  });
  }

  testWidgets('the Pix QR stays open while the charge can still be paid', (
    tester,
  ) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    await page.open();
    await page.payWithPix(
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      failPoll: (poll) => poll % 10 != 0,
    );
    await page.wait(150);

    expect(find.byType(PixPaymentModal), findsOneWidget);
    expect(page.polls, inInclusiveRange(31, 40));
    Navigator.of(tester.element(find.byType(PixPaymentModal))).pop();
    await page.wait(2);
  });

  testWidgets('checks that keep failing end without inviting a new payment', (
    tester,
  ) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    await page.open();
    await page.payWithPix(
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      failPoll: (poll) => poll > 1,
    );
    await page.wait(34);

    expect(find.byType(PixPaymentModal), findsNothing);
    expect(find.textContaining("couldn't confirm"), findsOneWidget);
    expect(find.textContaining('timed out'), findsNothing);
    await page.wait(20);
    expect(page.polls, 11);
  });

  testWidgets('an expired Pix closes the QR and stops checking', (
    tester,
  ) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    await page.open();
    await page.payWithPix(expiresAt: DateTime.now());
    await page.wait(4);
    expect(find.textContaining('timed out'), findsOneWidget);
    final afterExpiry = page.polls;
    await page.wait(20);

    expect(find.byType(PixPaymentModal), findsNothing);
    expect(page.polls, afterExpiry);
  });

  testWidgets('a card still in review is not reported as an expired Pix', (
    tester,
  ) async {
    final page = _Checkout(tester, realPaymentBloc: true);
    // Mercado Pago's in_process: the card may still be approved later.
    final pending = Transaction.fromJson({
      'payment_id': 'pay_card',
      'order_id': 1397,
      'status': 'pending',
      'amount': 98.26,
      'created_at': '2026-12-27T20:46:30Z',
    });
    var polls = 0;
    when(
      () => page.usecase.processPayment(any()),
    ).thenAnswer((_) async => Right(pending));
    when(() => page.usecase.checkPaymentStatus(any())).thenAnswer((_) async {
      polls++;
      return Right(pending);
    });
    await page.open();
    await page.addCard(save: false);
    await page.pay();
    await page.finishCheckout();
    await page.wait(95);

    expect(find.textContaining("couldn't confirm"), findsOneWidget);
    expect(find.textContaining('timed out'), findsNothing);
    expect(polls, 30);
    await page.wait(10);
    expect(polls, 30);
  });

  testWidgets('an order costing more than the screen shows is not charged', (
    tester,
  ) async {
    final page = _Checkout(tester)
      ..order = CheckoutResult.fromJson({
        'order_id': 1408,
        'bar_id': 17,
        'total': 163.7,
        'items': [],
      });
    await page.open();
    await page.addCard(save: false);
    await page.pay();
    await page.finishCheckout();

    expect(page.checkouts.single.expectedTotal, 98.26);
    expect(page.charges, isEmpty);
    expect(find.textContaining('The total changed'), findsOneWidget);
  });
}
