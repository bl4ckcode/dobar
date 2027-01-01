import 'dart:async';

import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/network/error/failures.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_banner.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_host.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dartz/dartz.dart' show Left;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

import 'active_order_cubit_test.dart' show FakeStatusSource, MockOrderUsecase;

class _CartMock extends Mock implements CartBloc {}

class _SessionMock extends Mock implements SessionBloc {}

OrderModel _order(String status) => OrderModel(
  id: 1390,
  userId: 8,
  barId: 17,
  barName: 'Lapa Lounge Bar',
  status: status,
  orderType: 'dine_in',
  paymentMethod: 'card',
  paymentStatus: 'paid',
  subtotal: 0,
  tax: 0,
  tip: 0,
  deliveryFee: 0,
  discount: 0,
  totalPrice: 28.59,
  items: const [],
  createdAt: DateTime.now(),
  updatedAt: DateTime.now(),
);

void main() {
  late ActiveOrderCubit cubit;
  late List<FakeStatusSource> sources;
  late _SessionMock session;
  late _CartMock cart;
  late StreamController<CartState> cartStates;

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    sources = [];
    final usecase = MockOrderUsecase();
    when(
      () => usecase.getMyOrders(limit: 10),
    ).thenAnswer((_) async => const Left(ServerFailure('offline', null)));
    cubit = ActiveOrderCubit(
      orderUsecase: usecase,
      pollInterval: const Duration(hours: 1),
      sourceFactory: (_) async {
        final source = FakeStatusSource();
        sources.add(source);
        return source;
      },
    );
    cart = _CartMock();
    when(() => cart.state).thenReturn(const CartState.initial());
    cartStates = StreamController<CartState>.broadcast();
    when(() => cart.stream).thenAnswer((_) => cartStates.stream);
    session = _SessionMock();
    when(() => session.state).thenReturn(const SessionState.initial());
    when(() => session.stream).thenAnswer((_) => const Stream.empty());
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: getBarzLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ActiveOrderHost(
          cubit: cubit,
          sessionBloc: session,
          cartBloc: cart,
          child: child!,
        ),
        home: Scaffold(
          body: Center(child: ActiveOrderBanner(cubit: cubit)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('banner appears only for an in-progress order', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('active_order_banner')), findsNothing);

    cubit.trackOrder(_order('preparing'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('active_order_banner')), findsOneWidget);
    expect(find.text('Being prepared'), findsOneWidget);
    expect(find.text('Order #1390 · Lapa Lounge Bar'), findsOneWidget);

    await cubit.reset();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('active_order_banner')), findsNothing);
  });

  testWidgets('updates accumulate and delivery stays on the badge', (
    tester,
  ) async {
    await pump(tester);
    cubit.trackOrder(_order('preparing'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);

    sources.single.push(1390, OrderStatus.ready);
    await tester.pumpAndSettle();
    expect(find.text('Ready!'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    sources.single.push(1390, OrderStatus.completed);
    await tester.pumpAndSettle();
    expect(find.text('Delivered'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('active_order_delivered')),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);

    cubit.markSeen(1390);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('active_order_banner')), findsNothing);
  });

  testWidgets('a paid order reloads the cart still waiting for it', (
    tester,
  ) async {
    CheckoutSuccess pending(int id) => CheckoutSuccess(
      result: CheckoutResult.fromJson({'order_id': id, 'total': 28.59}),
    );
    when(() => cart.state).thenReturn(pending(1));
    await pump(tester);
    cubit.trackOrder(_order('confirmed'));
    await tester.pumpAndSettle();
    verifyNever(() => cart.add(const LoadCart()));

    when(() => cart.state).thenReturn(pending(1390));
    sources.single.push(1390, OrderStatus.preparing);
    await tester.pumpAndSettle();
    verify(() => cart.add(const LoadCart())).called(1);

    await cubit.reset();
  });

  testWidgets('a checkout answered before the payment is reloaded once', (
    tester,
  ) async {
    final stale = CheckoutSuccess(
      result: CheckoutResult.fromJson({'order_id': 1390, 'total': 28.59}),
    );
    final loading = CartLoaded(
      cart: CartModel(
        id: 0,
        userId: 0,
        items: const [],
        totalItems: 0,
        subtotal: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
      isLoading: true,
    );
    when(() => cart.state).thenReturn(loading);
    await pump(tester);
    cubit.trackOrder(_order('preparing'));
    await tester.pumpAndSettle();
    verifyNever(() => cart.add(const LoadCart()));

    when(() => cart.state).thenReturn(stale);
    cartStates.add(stale);
    await tester.pumpAndSettle();
    verify(() => cart.add(const LoadCart())).called(1);

    // Still unpaid after the reload: no further request.
    cartStates
      ..add(loading)
      ..add(stale);
    await tester.pumpAndSettle();
    verifyNever(() => cart.add(const LoadCart()));

    await cubit.reset();
  });
}
