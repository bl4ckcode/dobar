import 'dart:async';

import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/cart/presentation/pages/cart_page.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:barz/ui/screens/home_wireframe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

class _MockCartBloc extends Mock implements CartBloc {
  @override
  String notes = '';
}

class _MockCheckinBloc extends Mock implements CheckinBloc {}

class _MockActiveOrders extends Mock implements ActiveOrderCubit {}

void main() {
  testWidgets('Home shortcut reopens the same pending payment after back', (
    tester,
  ) async {
    final cart = _MockCartBloc();
    final checkin = _MockCheckinBloc();
    final states = StreamController<CartState>.broadcast();
    final empty = CartLoaded(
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
    CartState state = empty;
    when(() => cart.state).thenAnswer((_) => state);
    when(() => cart.stream).thenAnswer((_) => states.stream);
    GoogleFonts.config.allowRuntimeFetching = false;
    when(() => checkin.state).thenReturn(
      CheckinState(
        activeCheckin: CheckinModel(
          id: 1,
          userId: 1,
          barId: 7,
          barName: 'Bar',
          status: CheckinStatus.active,
          checkedInAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      ),
    );
    when(() => checkin.refresh()).thenAnswer((_) async => true);
    final activeOrders = _MockActiveOrders();
    when(() => activeOrders.state).thenReturn(const ActiveOrderState());
    when(() => activeOrders.stream).thenAnswer((_) => const Stream.empty());
    when(() => activeOrders.refresh()).thenAnswer((_) async {});
    getItInjector.registerSingleton<ActiveOrderCubit>(activeOrders);
    when(() => checkin.stream).thenAnswer((_) => const Stream.empty());
    getItInjector.registerSingleton<CartBloc>(cart);
    getItInjector.registerSingleton<CheckinBloc>(checkin);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomeWireframe()),
        GoRoute(path: '/cart', builder: (_, _) => const CartPage()),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await states.close();
      await getItInjector.reset();
    });

    await tester.pumpWidget(
      MaterialApp.router(
        theme: getBarzLightTheme(),
        routerConfig: router,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    final shortcut = find.byIcon(Icons.shopping_cart_outlined);
    expect(shortcut, findsNothing);

    final pending = CheckoutResult.fromJson({
      'order_id': 42,
      'bar_id': 7,
      'items': [
        {
          'menu_item_id': 3,
          'menu_item_name': 'Water',
          'quantity': 1,
          'unit_price': 5,
        },
      ],
      'total': 5,
    });
    state = empty.copyWith(
      cart: empty.cart.copyWith(items: pending.items, totalItems: 1),
    );
    states.add(state);
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);

    state = CartState.checkoutSuccess(result: pending);
    states.add(state);
    await tester.pumpAndSettle();

    expect(shortcut, findsOneWidget);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byType(FilledButton), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.arrow_left));
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
    expect((cart.state as CheckoutSuccess).result.orderId, 42);

    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byIcon(LucideIcons.arrow_left), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
  });
}
