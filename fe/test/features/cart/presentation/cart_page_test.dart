import 'package:barz/core/design/theme/barz_theme.dart';
import 'package:barz/core/network/error/failures.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_bloc.dart';
import 'package:barz/features/cart/presentation/bloc/cart_event.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/cart/presentation/widgets/widgets.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/widgets/active_order_card.dart';
import 'package:barz/features/orders/presentation/widgets/recent_orders.dart';
import 'package:barz/l10n/app_localizations.dart';
import 'package:dartz/dartz.dart' show Left, Right;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'cart_page_fixtures.dart';

void main() {
  final active = order(1042, status: 'preparing');
  final past = [
    order(1038, status: 'completed', minutesAgo: 3000),
    order(1021, status: 'completed', barName: null, minutesAgo: 6000),
    order(1014, status: 'cancelled', payment: 'failed', minutesAgo: 9000),
  ];

  cartPageTest('checked-in hub shows order, cart, payment and history', (
    tester,
  ) async {
    final harness = CartPageHarness(
      cart: loadedCart(),
      checkinBar: 7,
      orders: ordersPage([active, ...past]),
    );
    await harness.pump(tester);

    expect(find.text('Carrinho e pedidos'), findsOneWidget);
    expect(find.byType(ActiveOrderCard), findsOneWidget);
    expect(find.byType(CartItemCard), findsNWidgets(2));
    expect(find.byType(OrderRow), findsNWidgets(3));
    expect(find.text('Pedido #1021'), findsOneWidget);
    expect(find.textContaining(r'R$'), findsWidgets);
    expect(find.text('Ir para pagamento'), findsOneWidget);
    expect(find.byIcon(LucideIcons.arrow_left), findsNothing);

    await tester.tap(find.byType(ActiveOrderCard));
    await tester.pumpAndSettle();
    expect(harness.visited, contains('/order/1042'));
  });

  cartPageTest('hub without a check-in shows only recent orders', (
    tester,
  ) async {
    final harness = CartPageHarness(
      cart: unpaidState(),
      orders: ordersPage([
        order(1043, status: 'pending', payment: 'pending', minutesAgo: 1),
        active,
        ...past,
      ]),
    );
    await harness.pump(tester);

    expect(find.text('Seus pedidos'), findsOneWidget);
    expect(find.byType(OrderRow), findsNWidgets(3));
    expect(find.byType(ActiveOrderCard), findsNothing);
    expect(find.byType(UnpaidOrderCard), findsNothing);
    expect(find.byType(CheckoutBar), findsNothing);
    expect(harness.visited, isEmpty);
  });

  cartPageTest('pages until three paid orders are found', (tester) async {
    final harness = CartPageHarness(cart: loadedCart());
    PaginatedOrders page(List<OrderModel> orders, String? next) =>
        PaginatedOrders(
          orders: orders,
          hasMore: next != null,
          nextCursor: next,
        );
    when(
      () => harness.orderUsecase.getMyOrders(
        limit: any(named: 'limit'),
        cursor: any(named: 'cursor'),
        status: any(named: 'status'),
      ),
    ).thenAnswer((call) async {
      final cursor = call.namedArguments[#cursor] as String?;
      return Right(
        cursor == null
            ? page([order(9, status: 'pending', payment: 'pending')], 'next')
            : page(past, null),
      );
    });
    await harness.pump(tester);

    expect(find.byType(OrderRow), findsNWidgets(3));
  });

  cartPageTest('cart and orders fail independently and can be retried', (
    tester,
  ) async {
    final empty = loadedCart(items: const []);
    final cartDown = CartPageHarness(
      cart: empty.copyWith(cart: empty.cart.withSyncFailure()),
      checkinBar: 7,
      orders: ordersPage(past),
    );
    await cartDown.pump(tester);
    expect(find.text('Não foi possível atualizar o carrinho.'), findsOneWidget);
    expect(find.byType(OrderRow), findsNWidgets(3));
    cartDown.events.clear();
    await tester.tap(find.text('Tentar Novamente'));
    expect(cartDown.events.single, const LoadCart(barId: 7));
  });

  cartPageTest('orders failing keeps the cart payable', (tester) async {
    final harness = CartPageHarness(
      cart: loadedCart(),
      checkinBar: 7,
      orders: const Left(ServerFailure('down', 500)),
    );
    await harness.pump(tester);
    expect(find.text('Não foi possível carregar os pedidos.'), findsOneWidget);
    expect(find.byType(CheckoutBar), findsOneWidget);
  });

  cartPageTest('a cart from another venue is read-only and names both', (
    tester,
  ) async {
    final harness = CartPageHarness(cart: loadedCart(), checkinBar: 9);
    await harness.pump(tester);

    expect(
      find.text(
        'Estes itens são do Bar do João. Você está no Boteco da Praça.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Fazer check-in no Bar do João'), findsOneWidget);
    expect(find.byType(CheckoutBar), findsNothing);
    expect(find.byIcon(LucideIcons.plus), findsNothing);

    await tester.tap(find.text('Ver cardápio do Boteco da Praça'));
    await tester.pumpAndSettle();
    expect(harness.visited, contains('/bar/9'));
  });

  cartPageTest('unpaid order replaces the cart and expires with the check-in', (
    tester,
  ) async {
    final harness = CartPageHarness(
      cart: unpaidState(),
      checkinBar: 7,
      orders: ordersPage(past),
    );
    await harness.pump(tester);
    expect(find.byType(UnpaidOrderCard), findsOneWidget);
    expect(find.byType(CartSection), findsNothing);
    expect(find.byType(OrderRow), findsNWidgets(3));

    harness.emitCheckin(null);
    await tester.pumpAndSettle();
    expect(find.byType(UnpaidOrderCard), findsNothing);

    harness.events.clear();
    harness.emitCheckin(9);
    await tester.pump();
    await tester.pump();
    expect(harness.events, contains(const LoadCart(barId: 9)));
  });

  cartPageTest('resuming an unpaid order opens checkout', (tester) async {
    final harness = CartPageHarness(cart: unpaidState(), checkinBar: 7);
    await harness.pump(tester);
    await tester.tap(find.text('Continuar pagamento'));
    await tester.pumpAndSettle();
    expect(harness.visited, contains('/checkout'));
  });

  cartPageTest('removing an item offers undo with the same quantity', (
    tester,
  ) async {
    final harness = CartPageHarness(cart: loadedCart(), checkinBar: 7);
    await harness.pump(tester);
    harness.events.clear();

    await tester.tap(find.byTooltip('Remover Chopp Pilsen'));
    await tester.pumpAndSettle();
    expect(harness.events.single, const RemoveFromCart(menuItemId: 1));

    await tester.tap(find.text('Desfazer'));
    expect(
      harness.events.last,
      const AddToCart(
        menuItemId: 1,
        barId: 7,
        menuItemName: 'Chopp Pilsen',
        quantity: 2,
        unitPrice: 12.9,
        restoreOnly: true,
      ),
    );
    await tester.pumpAndSettle();
  });

  cartPageTest('a server price change is announced and blocks nothing', (
    tester,
  ) async {
    final harness = CartPageHarness(cart: loadedCart(), checkinBar: 7);
    await harness.pump(tester);
    harness.emitCart(loadedCart(isLoading: true));
    await tester.pumpAndSettle();
    expect(find.text('Atualizando...'), findsOneWidget);

    harness.emitCart(
      loadedCart(items: [cartItem(1, 'Chopp Pilsen', 14.9, quantity: 2)]),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('O preço de um item mudou. Confira o novo total.'),
      findsOneWidget,
    );
    expect(find.text('Ir para pagamento'), findsOneWidget);
  });

  for (final width in [360.0, 402.0, 600.0]) {
    cartPageTest(
      'toolbar keeps its caption on one line at ${width.toInt()}px',
      (tester) async {
        final harness = CartPageHarness(cart: loadedCart(), checkinBar: 7);
        await harness.pump(tester, size: Size(width, 874));

        final caption = find.text('CARRINHO & SEUS PEDIDOS');
        expect(caption, findsOneWidget);
        expect(find.text('®'), findsOneWidget);
        expect(
          tester.getRect(caption).right,
          lessThan(tester.getRect(find.byIcon(LucideIcons.refresh_cw)).left),
        );
        expect(
          tester.getCenter(caption).dy,
          moreOrLessEquals(
            tester.getCenter(find.byIcon(LucideIcons.sun)).dy,
            epsilon: 1,
          ),
        );
      },
    );
  }

  for (final failed in [false, true]) {
    cartPageTest(
      'refresh ${failed ? 'failure stays silent' : 'is confirmed'}',
      (tester) async {
        final harness = CartPageHarness(
          cart: loadedCart(),
          checkinBar: 7,
          orders: ordersPage(past),
        );
        await harness.pump(tester);
        harness.events.clear();
        await tester.tap(find.byIcon(LucideIcons.refresh_cw));
        await tester.pump();
        expect(harness.events, contains(const SyncCart(force: true)));
        final settled = loadedCart();
        harness.emitCart(
          failed
              ? settled.copyWith(cart: settled.cart.withSyncFailure())
              : settled,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Pedidos e carrinho atualizados'),
          failed ? findsNothing : findsOneWidget,
        );
      },
    );
  }

  cartPageTest('skeletons pulse until loaded and honour reduced motion', (
    tester,
  ) async {
    Widget page({required bool still}) => MaterialApp(
      theme: getBarzDarkTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: const HubSkeleton(),
      ),
    );
    final harness = CartPageHarness(cart: loadedCart());
    await harness.pump(tester);
    await tester.pumpWidget(page(still: false));
    await tester.pump(const Duration(seconds: 5));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(page(still: true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  cartPageTest('focused mode replaces the hero with a strip', (tester) async {
    final harness = CartPageHarness(
      cart: loadedCart(),
      checkinBar: 7,
      orders: ordersPage([active]),
    );
    await harness.pump(tester, mode: CartPageMode.focused);

    expect(find.text('Seu Carrinho'), findsOneWidget);
    expect(find.text('Bar do João · 2 itens'), findsOneWidget);
    expect(find.byType(ActiveOrderStrip), findsOneWidget);
    expect(find.byType(ActiveOrderCard), findsNothing);
    expect(find.byType(RecentOrdersSection), findsNothing);
    expect(find.byIcon(LucideIcons.arrow_left), findsOneWidget);
  });

  cartPageTest('empty hub offers check-in and bars', (tester) async {
    final harness = CartPageHarness(cart: loadedCart(items: const []));
    await harness.pump(tester);
    expect(find.text('Nenhum pedido ainda'), findsOneWidget);
    await tester.tap(find.text('Encontrar bares'));
    await tester.pumpAndSettle();
    expect(harness.visited, contains('/find'));
  });

  for (final (width, scale) in [(320.0, 1.0), (320.0, 2.0), (1200.0, 1.0)]) {
    cartPageTest('lays out at ${width.toInt()}px and ${scale}x text', (
      tester,
    ) async {
      const long = 'Porção especial de batatas rústicas com molho da casa';
      final harness = CartPageHarness(
        cart: loadedCart(
          items: [for (var i = 0; i < 12; i++) cartItem(i, long, 32.9)],
        ),
        checkinBar: 7,
        orders: ordersPage([active, ...past]),
      );
      await harness.pump(
        tester,
        size: Size(width, 800),
        textScale: scale,
        dark: false,
      );
      await tester.tap(find.text('Total'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Subtotal'), findsOneWidget);
    });
  }

  group('switch venue', () {
    Future<List<bool>> tapAdd(
      WidgetTester tester, {
      int barId = 9,
      bool resolvable = true,
    }) async {
      final answers = <bool>[];
      final harness = CartPageHarness(cart: loadedCart());
      when(
        () => harness.cartBloc.resolveFor(any()),
      ).thenAnswer((_) async => resolvable ? harness.cartBloc.state : null);
      await harness.pump(
        tester,
        size: const Size(390, 844),
        wrap: (_) => BlocProvider<CartBloc>.value(
          value: harness.cartBloc,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await confirmCartVenue(
                    context,
                    barId: barId,
                    barName: 'Boteco da Praça',
                    itemName: 'Gin Tônica',
                  ),
                ),
                child: const Text('add'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('add'));
      await tester.pumpAndSettle();
      expect(harness.events, isEmpty);
      return answers;
    }

    cartPageTest('confirms, keeps and dismisses', (tester) async {
      final answers = await tapAdd(tester);
      expect(
        find.text(
          'Seu carrinho tem 2 itens do Bar do João. Para adicionar Gin '
          'Tônica, do Boteco da Praça, vamos esvaziar o carrinho atual.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Esvaziar e adicionar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manter carrinho atual'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('add'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(answers, [true, false, false]);
    });

    cartPageTest('same venue adds without asking', (tester) async {
      expect(await tapAdd(tester, barId: 7), [true]);
      expect(find.byType(SwitchVenueSheet), findsNothing);
    });

    cartPageTest('an unknown cart is never replaced', (tester) async {
      expect(await tapAdd(tester, resolvable: false), [false]);
      expect(
        find.text('Não foi possível atualizar o carrinho.'),
        findsOneWidget,
      );
    });
  });

  test('unknown payment state keeps an order visible', () {
    expect(order(1, status: 'completed', payment: null).isUnpaid, isFalse);
    expect(order(1, status: 'pending', payment: 'failed').isUnpaid, isTrue);
    expect(order(1, status: 'canceled', payment: 'pending').isUnpaid, isFalse);
  });
}
