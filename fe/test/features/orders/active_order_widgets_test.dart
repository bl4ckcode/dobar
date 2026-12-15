import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_banner.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_host.dart';
import 'package:barz/features/session/presentation/bloc/session_bloc.dart';
import 'package:barz/features/session/presentation/bloc/session_state.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mocktail/mocktail.dart';

import 'active_order_cubit_test.dart' show FakeStatusSource, MockOrderUsecase;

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

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    sources = [];
    final usecase = MockOrderUsecase();
    cubit = ActiveOrderCubit(
      orderUsecase: usecase,
      pollInterval: const Duration(hours: 1),
      sourceFactory: (_) async {
        final source = FakeStatusSource();
        sources.add(source);
        return source;
      },
    );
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
        builder: (context, child) =>
            ActiveOrderHost(cubit: cubit, sessionBloc: session, child: child!),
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

    sources.single.push(1390, OrderStatus.completed);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('active_order_banner')), findsNothing);

    await cubit.reset();
  });

  testWidgets('status changes are announced on any screen', (tester) async {
    await pump(tester);
    cubit.trackOrder(_order('preparing'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SnackBar), findsNothing, reason: 'no notice on load');

    sources.single.push(1390, OrderStatus.ready);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Your order is ready!'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);

    await cubit.reset();
    await tester.pump(const Duration(seconds: 6));
  });
}
