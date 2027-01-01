import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/cart/presentation/cart_hub_view.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cart_page_fixtures.dart';

void main() {
  CartPanel panel(
    CartState cart, {
    CartPageMode mode = CartPageMode.hub,
    int? checkinBar = 7,
  }) => resolveCartPanel(
    mode: mode,
    cart: cart,
    checkin: checkinBar == null ? null : checkinAt(checkinBar),
    checkinKnown: true,
  );

  group('cart panel', () {
    test('hub without a check-in hides cart and unpaid order', () {
      expect(panel(loadedCart(), checkinBar: null), isA<CartPanelHidden>());
      expect(panel(unpaidState(), checkinBar: null), isA<CartPanelHidden>());
    });

    test(
      'focused without a check-in is read-only and hides the unpaid order',
      () {
        final items = panel(
          loadedCart(),
          mode: CartPageMode.focused,
          checkinBar: null,
        );
        expect((items as CartPanelItems).access, CartAccess.checkinRequired);
        expect(
          panel(unpaidState(), mode: CartPageMode.focused, checkinBar: null),
          isA<CartPanelEmpty>(),
        );
      },
    );

    test(
      'items decide the venue even when the bloc was opened for another',
      () {
        final items =
            panel(loadedCart(stateBarId: 9), checkinBar: 9) as CartPanelItems;
        expect(items.venueId, 7);
        expect(items.access, CartAccess.otherVenue);
      },
    );

    test('unpaid order needs a check-in at its own venue', () {
      expect(panel(unpaidState()), isA<CartPanelUnpaid>());
      expect(
        panel(unpaidState(), checkinBar: 9),
        isNot(isA<CartPanelUnpaid>()),
      );
    });

    test('a failed load is not an empty cart', () {
      final empty = loadedCart(items: const []);
      expect(panel(empty), isA<CartPanelEmpty>());
      expect(
        panel(empty.copyWith(cart: empty.cart.withSyncFailure())),
        isA<CartPanelFailed>(),
      );
    });
  });

  group('hub orders', () {
    final orders = [
      order(5, status: 'preparing', minutesAgo: 5),
      order(4, status: 'pending', payment: 'pending', minutesAgo: 8),
      order(3, status: 'confirmed', minutesAgo: 10),
      order(2, status: 'completed', minutesAgo: 2000),
      order(1, status: 'cancelled', payment: 'failed', minutesAgo: 3000),
      order(0, status: 'delivered', payment: null, minutesAgo: 4000),
    ];
    HubOrders resolve({
      ActiveOrderState live = const ActiveOrderState(),
      bool checkedIn = true,
    }) => resolveHubOrders(
      orders: orders,
      live: live,
      checkedIn: checkedIn,
      isActive: (order) => OrderStatus.fromString(order.status).isActive,
    );

    test('without a check-in only the last three paid orders appear', () {
      final result = resolve(checkedIn: false);
      expect(result.hero, isNull);
      expect(result.recent.map((e) => e.order.id), [5, 3, 2]);
    });

    test('newest active order leads and nothing is repeated', () {
      final result = resolve();
      expect(result.hero?.order.id, 5);
      expect(result.hero?.isLive, isFalse);
      expect(result.others.map((e) => e.order.id), [3]);
      expect(result.recent.map((e) => e.order.id), [2, 1, 0]);
    });

    test('tracking an older active order does not replace the newest', () {
      final result = resolve(
        live: ActiveOrderState(
          order: orders[2],
          status: OrderStatus.confirmed,
          isLive: true,
        ),
      );
      expect(result.hero?.order.id, 5);
      expect(result.others.single.order.id, 3);
      expect(result.others.single.isLive, isTrue);
    });

    test('structured issue identifies only one of two same-named items', () {
      final first = loadedCart().cart.items.first;
      final second = CartItemModel(
        id: first.id,
        cartId: first.cartId,
        menuItemId: first.menuItemId + 1,
        barId: first.barId,
        menuItemName: first.menuItemName,
        quantity: first.quantity,
        unitPrice: first.unitPrice,
        totalPrice: first.totalPrice,
      );
      final cart = loadedCart(items: [first, second]).cart.copyWith(
        validationIssues: [
          ValidationIssue.fromJson({
            'severity': 'warning',
            'related_field': 'items',
            'message': '${first.menuItemName} is currently unavailable',
            'menu_item_id': first.menuItemId,
          }),
        ],
      );
      expect(cart.isUnavailable(first), isTrue);
      expect(cart.isUnavailable(second), isFalse);
    });

    test('a finished order leads until it is opened', () {
      final finished = ActiveOrderState(
        order: orders.first,
        status: OrderStatus.completed,
        unseenUpdates: 1,
      );
      expect(resolve(live: finished).hero?.status, OrderStatus.completed);
      final opened = resolve(live: finished.copyWith(unseenUpdates: 0));
      expect(opened.hero?.order.id, 3);
      expect(opened.recent.first.order.id, 5);
      expect(opened.recent.first.status, OrderStatus.completed);
    });

    test('an unpaid tracked order is never shown as in progress', () {
      final result = resolve(
        live: ActiveOrderState(order: orders[1], status: OrderStatus.pending),
      );
      expect(result.hero?.order.id, 5);
      expect(result.recent.map((e) => e.order.id), isNot(contains(4)));
    });
  });
}
