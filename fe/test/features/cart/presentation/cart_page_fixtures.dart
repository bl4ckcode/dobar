import 'dart:async';

import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/network/error/failures.dart';
import 'package:barz/core/router/app_routes.dart';
import 'package:barz/core/theme/theme_cubit.dart';
import 'package:barz/core/utils/injections.dart';
import 'package:barz/features/bars/domain/models/bar_model.dart';
import 'package:barz/features/bars/domain/usecases/bar_usecase.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/pages/cart_page.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/domain/usecases/order_usecase.dart';
import 'package:barz/features/orders/presentation/bloc/order_bloc.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dartz/dartz.dart' show Either, Left, Right;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

class MockCartBloc extends Mock implements CartBloc {
  @override
  String notes = '';
}

class MockCheckinBloc extends Mock implements CheckinBloc {}

class MockBarUsecase extends Mock implements BarUsecase {}

class MockOrders extends Mock implements OrderUsecase {}

class MockThemeCubit extends Mock implements ThemeCubit {}

const barNames = {7: 'Bar do João', 9: 'Boteco da Praça'};

CheckinModel checkinAt(int barId) => CheckinModel(
  id: 1,
  userId: 1,
  barId: barId,
  barName: barNames[barId]!,
  tableNumber: '12',
  status: CheckinStatus.active,
  checkedInAt: DateTime.now(),
  expiresAt: DateTime.now().add(const Duration(hours: 2)),
);

CartItemModel cartItem(int id, String name, double price, {int quantity = 1}) =>
    CartItemModel(
      id: id,
      cartId: 1,
      menuItemId: id,
      barId: 7,
      menuItemName: name,
      quantity: quantity,
      unitPrice: price,
      totalPrice: price * quantity,
    );

CartLoaded loadedCart({
  List<CartItemModel>? items,
  int? stateBarId = 7,
  bool isLoading = false,
}) {
  final lines =
      items ??
      [
        cartItem(1, 'Chopp Pilsen', 12.9, quantity: 2),
        cartItem(2, 'Porção de fritas', 32.9),
      ];
  return CartLoaded(
    cart: CartModel(
      id: 1,
      userId: 1,
      items: lines,
      totalItems: lines.length,
      subtotal: lines.fold(0, (sum, item) => sum + item.totalPrice),
      createdAt: DateTime(2027),
      updatedAt: DateTime(2027),
    ),
    barId: stateBarId,
    isLoading: isLoading,
  );
}

CartState unpaidState() => CartState.checkoutSuccess(
  result: CheckoutResult(
    orderId: 1043,
    barId: 7,
    items: [cartItem(1, 'Chopp Pilsen', 12.9, quantity: 2)],
    status: 'pending',
    paymentStatus: 'pending',
    total: 25.8,
    message: '',
  ),
);

OrderModel order(
  int id, {
  required String status,
  String? payment = 'paid',
  String? barName = 'Bar do João',
  int minutesAgo = 12,
}) {
  final created = DateTime.now().subtract(Duration(minutes: minutesAgo));
  return OrderModel(
    id: id,
    userId: 1,
    barId: 7,
    barName: barName,
    status: status,
    orderType: 'dine_in',
    paymentMethod: 'pix',
    paymentStatus: payment,
    subtotal: 58.7,
    tax: 0,
    tip: 0,
    deliveryFee: 0,
    discount: 0,
    totalPrice: 58.7,
    items: [
      OrderItemModel(
        id: 1,
        orderId: id,
        menuItemId: 1,
        menuItemName: 'Chopp Pilsen',
        quantity: 2,
        unitPrice: 12.9,
        totalPrice: 25.8,
      ),
      OrderItemModel(
        id: 2,
        orderId: id,
        menuItemId: 2,
        menuItemName: 'Porção de fritas',
        quantity: 1,
        unitPrice: 32.9,
        totalPrice: 32.9,
      ),
    ],
    createdAt: created,
    updatedAt: created,
  );
}

void cartPageTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    await body(tester);
    await getItInjector<ActiveOrderCubit>().reset();
  });
}

class CartPageHarness {
  CartPageHarness({
    required CartState cart,
    int? checkinBar,
    Either<Failure, PaginatedOrders>? orders,
  }) : _cartState = cart,
       _checkinState = CheckinState(
         activeCheckin: checkinBar == null ? null : checkinAt(checkinBar),
       ) {
    GoogleFonts.config.allowRuntimeFetching = false;
    registerFallbackValue(const LoadCart());
    when(() => cartBloc.state).thenAnswer((_) => _cartState);
    when(() => cartBloc.stream).thenAnswer((_) => _cartStates.stream);
    when(() => cartBloc.add(any())).thenAnswer(
      (call) => events.add(call.positionalArguments.single as CartEvent),
    );
    when(() => checkinBloc.state).thenAnswer((_) => _checkinState);
    when(() => checkinBloc.stream).thenAnswer((_) => _checkinStates.stream);
    when(
      () => checkinBloc.refresh(barId: any(named: 'barId')),
    ).thenAnswer((_) async => _checkinState.isCheckedIn);
    when(() => bars.getBar(any())).thenAnswer(
      (call) async => Right(
        BarModel(
          id: call.positionalArguments.single as int,
          name: barNames[call.positionalArguments.single]!,
          address: '',
          phoneNumber: '',
          email: '',
        ),
      ),
    );
    final page =
        orders ?? Right(PaginatedOrders(orders: const [], hasMore: false));
    when(
      () => orderUsecase.getMyOrders(
        limit: any(named: 'limit'),
        cursor: any(named: 'cursor'),
        status: any(named: 'status'),
      ),
    ).thenAnswer((_) async => page);
    when(
      () => orderUsecase.getOrder(any()),
    ).thenAnswer((_) async => const Left(ServerFailure('offline', null)));
    activeOrders = ActiveOrderCubit(
      orderUsecase: orderUsecase,
      sourceFactory: (_) async => null,
    );
    when(() => theme.state).thenReturn(ThemeMode.dark);
    when(() => theme.stream).thenAnswer((_) => const Stream.empty());
  }

  final cartBloc = MockCartBloc();
  final checkinBloc = MockCheckinBloc();
  final bars = MockBarUsecase();
  final orderUsecase = MockOrders();
  final theme = MockThemeCubit();
  late final ActiveOrderCubit activeOrders;
  final events = <CartEvent>[];
  final visited = <String>[];
  final _cartStates = StreamController<CartState>.broadcast();
  final _checkinStates = StreamController<CheckinState>.broadcast();
  CartState _cartState;
  CheckinState _checkinState;

  void emitCart(CartState state) {
    _cartState = state;
    _cartStates.add(state);
  }

  void emitCheckin(int? barId) {
    _checkinState = CheckinState(
      activeCheckin: barId == null ? null : checkinAt(barId),
    );
    _checkinStates.add(_checkinState);
  }

  Future<void> pump(
    WidgetTester tester, {
    CartPageMode mode = CartPageMode.hub,
    Size size = const Size(390, 1400),
    bool dark = true,
    double textScale = 1,
    Widget Function(Widget page)? wrap,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await getItInjector.reset();
    getItInjector
      ..registerSingleton<CartBloc>(cartBloc)
      ..registerSingleton<CheckinBloc>(checkinBloc)
      ..registerSingleton<BarUsecase>(bars)
      ..registerSingleton<ActiveOrderCubit>(activeOrders)
      ..registerFactory<OrderBloc>(() => OrderBloc(orderUsecase: orderUsecase));
    final page = CartPage(mode: mode);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => wrap?.call(page) ?? page),
        for (final path in [
          AppRoute.bar.path,
          AppRoute.order.path,
          AppRoute.orders.path,
          AppRoute.checkout.path,
          AppRoute.checkin.path,
          AppRoute.find.path,
        ])
          GoRoute(
            path: path,
            builder: (_, state) {
              visited.add(state.uri.path);
              return const Scaffold(body: Text('destination'));
            },
          ),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await activeOrders.close();
      await _cartStates.close();
      await _checkinStates.close();
      await getItInjector.reset();
    });
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>.value(
        value: theme,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          routerConfig: router,
          theme: dark ? getBarzDarkTheme() : getBarzLightTheme(),
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Either<Failure, PaginatedOrders> ordersPage(List<OrderModel> orders) =>
    Right(PaginatedOrders(orders: orders, hasMore: false));
