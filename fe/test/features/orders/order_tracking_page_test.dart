import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_bloc.dart';
import 'package:barz/features/checkin/presentation/bloc/checkin_state.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/bloc/order_bloc.dart';
import 'package:barz/features/orders/presentation/bloc/order_event.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/pages/order_tracking_page.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

import 'active_order_cubit_test.dart' show FakeStatusSource, MockOrderUsecase;

class _SessionMock extends Mock implements SessionBloc {}

class _CheckinMock extends Mock implements CheckinBloc {}

Map<String, dynamic> timeline(String status) => {
  'id': 1390,
  'user_id': 8,
  'bar_id': 17,
  'bar_name': 'Lapa Lounge Bar',
  'status': status,
  'order_type': 'dine_in',
  'payment_method': 'card',
  'payment_status': 'paid',
  'total_price': 28.59,
  'items': [
    {
      'id': 1,
      'order_id': 1390,
      'menu_item_id': 4,
      'menu_item_name': 'Heineken',
      'quantity': 2,
      'unit_price': 9.5,
      'total_price': 19.0,
    },
    {
      'id': 2,
      'order_id': 1390,
      'menu_item_id': 5,
      'menu_item_name': 'Gin Tonic',
      'quantity': 1,
      'unit_price': 9.59,
      'total_price': 9.59,
    },
  ],
  'created_at': DateTime.now()
      .toUtc()
      .subtract(const Duration(minutes: 7))
      .toIso8601String()
      .replaceAll('Z', ''),
  'updated_at': DateTime.now().toUtc().toIso8601String().replaceAll('Z', ''),
  // The backend sent null timestamps; this crashed the page before.
  'status_history': [
    {'id': 1, 'order_id': 1390, 'status': 'pending', 'timestamp': null},
  ],
};

void main() {
  late MockOrderUsecase usecase;
  late ActiveOrderCubit activeOrders;
  late List<FakeStatusSource> sources;
  late String serverStatus;
  late GoRouter router;

  setUp(() {
    usecase = MockOrderUsecase();
    sources = [];
    serverStatus = 'preparing';
    when(() => usecase.getOrderTimeline(1390)).thenAnswer(
      (_) async => Right(OrderModel.fromJson(timeline(serverStatus))),
    );
    when(() => usecase.getOrder(1390)).thenAnswer(
      (_) async => Right(OrderModel.fromJson(timeline(serverStatus))),
    );
    activeOrders = ActiveOrderCubit(
      orderUsecase: usecase,
      pollInterval: const Duration(hours: 1),
      sourceFactory: (orderId) async {
        final source = FakeStatusSource();
        sources.add(source);
        return source;
      },
    );
  });

  tearDown(() => activeOrders.close());

  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(1280, 1600),
    bool dark = true,
    bool reduceMotion = false,
  }) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = _SessionMock();
    when(() => session.state).thenReturn(const SessionState.initial());
    when(() => session.stream).thenAnswer((_) => const Stream.empty());
    when(() => session.close()).thenAnswer((_) async {});
    final checkin = _CheckinMock();
    when(() => checkin.state).thenReturn(const CheckinState());
    when(() => checkin.stream).thenAnswer((_) => const Stream.empty());
    when(() => checkin.close()).thenAnswer((_) async {});

    // Checkout opens tracking with context.go: nothing to pop.
    router = GoRouter(
      initialLocation: '/order/1390',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('HOME')),
        ),
        GoRoute(
          path: '/order/:orderId',
          builder: (_, _) => MultiBlocProvider(
            providers: [
              BlocProvider<SessionBloc>.value(value: session),
              BlocProvider<CheckinBloc>.value(value: checkin),
              BlocProvider(
                create: (_) =>
                    OrderBloc(orderUsecase: usecase)
                      ..add(const LoadOrderTimeline(orderId: 1390)),
              ),
            ],
            child: OrderTrackingPage(
              orderId: 1390,
              activeOrderCubit: activeOrders,
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        theme: dark ? getBarzDarkTheme() : getBarzLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('loads an order whose history has null timestamps', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Lapa Lounge Bar'), findsOneWidget);
    expect(find.text('IN PREPARATION'), findsOneWidget);
    // Wide screens lay the stages out in a row with a "NOW" caption.
    expect(find.text('NOW'), findsOneWidget);
    // Elapsed time counts from order creation, not from opening the page.
    expect(find.textContaining('07:'), findsOneWidget);
    // The open order becomes the app-wide live order.
    expect(activeOrders.state.order?.id, 1390);
    expect(sources.single.started, isTrue);

    await tester.pumpWidget(const SizedBox());
    await activeOrders.reset(); // app-wide cubit outlives the page
  });

  testWidgets('reflects live status changes', (tester) async {
    await pumpPage(tester);

    serverStatus = 'ready';
    sources.single.push(1390, OrderStatus.ready);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('READY FOR PICKUP'), findsOneWidget);
    verify(() => usecase.getOrderTimeline(1390)).called(2);

    await tester.pumpWidget(const SizedBox());
    await activeOrders.reset(); // app-wide cubit outlives the page
  });

  testWidgets('updates on a covered page stay unseen until it returns', (
    tester,
  ) async {
    await pumpPage(tester);
    router.push('/');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    serverStatus = 'ready';
    sources.single.push(1390, OrderStatus.ready);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(activeOrders.state.unseenUpdates, 1);

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(activeOrders.state.unseenUpdates, 0);

    await tester.pumpWidget(const SizedBox());
    await activeOrders.reset();
  });

  testWidgets('back goes home when there is nothing to pop', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.bySemanticsLabel('Back').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('HOME'), findsOneWidget);
    await activeOrders.reset();
  });

  testWidgets('shows the receipt with real items, payment and total', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.text('Your order'), findsOneWidget);
    expect(find.text('2 items'), findsOneWidget);
    expect(find.text('Heineken'), findsOneWidget);
    expect(find.text('2×'), findsOneWidget);
    expect(find.text('Paid via card'), findsOneWidget);
    expect(find.text(r'R$28.59'), findsOneWidget);
    // No digits invented from the order id any more.
    expect(find.textContaining('••'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await activeOrders.reset();
  });

  testWidgets('phone, light theme and reduced motion render without errors', (
    tester,
  ) async {
    serverStatus = 'pending';
    await pumpPage(
      tester,
      size: const Size(390, 1800),
      dark: false,
      reduceMotion: true,
    );

    expect(tester.takeException(), isNull);
    // Phones get the vertical timeline with a "NOW" pill on the active stage.
    expect(find.text('WAITING FOR CONFIRMATION'), findsOneWidget);
    expect(find.text('NOW'), findsOneWidget);
    expect(find.text('Call waiter'), findsOneWidget);
    // Reduced motion: no endless ping/pulse/shimmer animations are scheduled.
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await activeOrders.reset();
  });

  testWidgets('footer "Back to home" always goes home', (tester) async {
    await pumpPage(tester);

    await tester.ensureVisible(find.text('Back to home'));
    await tester.tap(find.text('Back to home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('HOME'), findsOneWidget);
    await activeOrders.reset();
  });
}
