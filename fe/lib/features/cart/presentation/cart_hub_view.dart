import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/features/cart/domain/models/cart_model.dart';
import 'package:barz/features/cart/presentation/bloc/cart_state.dart';
import 'package:barz/features/checkin/domain/models/checkin_model.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/presentation/cubit/active_order_cubit.dart';
import 'package:collection/collection.dart';

enum CartPageMode { focused, hub }

enum CartAccess { editable, checkinRequired, otherVenue }

sealed class CartPanel {
  const CartPanel();
}

class CartPanelHidden extends CartPanel {
  const CartPanelHidden();
}

class CartPanelLoading extends CartPanel {
  const CartPanelLoading();
}

class CartPanelFailed extends CartPanel {
  const CartPanelFailed();
}

class CartPanelEmpty extends CartPanel {
  const CartPanelEmpty();
}

class CartPanelUnpaid extends CartPanel {
  const CartPanelUnpaid(this.result);

  final CheckoutResult result;
}

class CartPanelItems extends CartPanel {
  const CartPanelItems({
    required this.state,
    required this.venueId,
    required this.access,
  });

  final CartLoaded state;
  final int? venueId;
  final CartAccess access;

  bool get editable => access == CartAccess.editable;
}

CartPanel resolveCartPanel({
  required CartPageMode mode,
  required CartState cart,
  required CheckinModel? checkin,
  required bool checkinKnown,
}) {
  if (checkin == null) {
    if (!checkinKnown) return const CartPanelLoading();
    if (mode == CartPageMode.hub) return const CartPanelHidden();
  }
  return switch (cart) {
    CheckoutSuccess(:final result) =>
      checkin == null
          ? const CartPanelEmpty()
          : checkin.barId == result.barId
          ? CartPanelUnpaid(result)
          : const CartPanelLoading(),
    CartLoaded(cart: final model, :final isLoading) =>
      model.items.isEmpty
          ? isLoading
                ? const CartPanelLoading()
                : model.syncFailed
                ? const CartPanelFailed()
                : const CartPanelEmpty()
          : CartPanelItems(
              state: cart,
              venueId: model.venueId ?? cart.barId,
              access: checkin == null
                  ? CartAccess.checkinRequired
                  : checkin.barId == (model.venueId ?? cart.barId)
                  ? CartAccess.editable
                  : CartAccess.otherVenue,
            ),
    CartError() => const CartPanelFailed(),
    _ => const CartPanelLoading(),
  };
}

class TrackedOrder {
  const TrackedOrder(
    this.order, {
    required this.status,
    this.isLive = false,
    this.unseenUpdates = 0,
  });

  final OrderModel order;
  final OrderStatus status;
  final bool isLive;
  final int unseenUpdates;
}

class HubOrders {
  const HubOrders({this.hero, this.others = const [], this.recent = const []});

  static const recentLimit = 3;

  final TrackedOrder? hero;
  final List<TrackedOrder> others;
  final List<TrackedOrder> recent;

  bool get isEmpty => hero == null && others.isEmpty && recent.isEmpty;
}

HubOrders resolveHubOrders({
  required List<OrderModel> orders,
  required ActiveOrderState live,
  required bool checkedIn,
  required bool Function(OrderModel order) isActive,
}) {
  final tracked = live.order;
  final liveStatus = live.status;
  final visible = orders
      .where((order) => !order.isUnpaid)
      .sorted((a, b) => b.createdAt.compareTo(a.createdAt))
      .map(
        (order) => TrackedOrder(
          order,
          status: order.id == tracked?.id && liveStatus != null
              ? liveStatus
              : OrderStatus.fromString(order.status),
        ),
      )
      .toList();
  if (!checkedIn) {
    return HubOrders(recent: visible.take(HubOrders.recentLimit).toList());
  }

  TrackedOrder? hero;
  TrackedOrder? liveEntry;
  if (tracked != null && liveStatus != null && live.showsBadge) {
    final copies = [tracked, ...orders.where((o) => o.id == tracked.id)];
    final paid = copies.any(
      (order) => liveStatus == OrderStatus.pending
          ? order.paymentStatus == 'paid'
          : !order.isUnpaid,
    );
    if (paid) {
      liveEntry = TrackedOrder(
        tracked,
        status: liveStatus,
        isLive: live.isLive,
        unseenUpdates: live.unseenUpdates,
      );
    }
  }
  final candidates = <TrackedOrder>[
    ...visible.where((entry) => entry.order.id != tracked?.id),
    ?liveEntry,
  ]..sort((a, b) => b.order.createdAt.compareTo(a.order.createdAt));
  final active = candidates
      .where(
        (entry) => entry.order.id == tracked?.id
            ? entry.status.isActive
            : isActive(entry.order),
      )
      .toList();
  if (live.hasUnseenResult) hero = liveEntry;
  if (hero == null && active.isNotEmpty) hero = active.removeAt(0);
  final shown = {
    if (hero != null) hero.order.id,
    for (final entry in active) entry.order.id,
  };
  return HubOrders(
    hero: hero,
    others: active,
    recent: visible
        .where((entry) => !shown.contains(entry.order.id))
        .take(HubOrders.recentLimit)
        .toList(),
  );
}
