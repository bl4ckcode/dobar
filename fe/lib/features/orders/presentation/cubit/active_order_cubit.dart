import 'dart:async';

import 'package:barz/core/services/websocket/order_tracking_service.dart';
import 'package:barz/core/services/websocket/websocket_service.dart';
import 'package:barz/features/orders/domain/models/order_model.dart';
import 'package:barz/features/orders/domain/usecases/order_usecase.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Opens a live status feed for [orderId]; returns null when it cannot (e.g.
/// no auth token), in which case the cubit relies on polling.
typedef OrderStatusSourceFactory =
    Future<OrderStatusSource?> Function(int orderId);

/// A status transition of the active order, used for in-app notifications.
class ActiveOrderChange extends Equatable {
  final int orderId;
  final OrderStatus from;
  final OrderStatus to;

  /// Distinguishes repeated identical transitions (e.g. two orders in a row).
  final int sequence;

  const ActiveOrderChange({
    required this.orderId,
    required this.from,
    required this.to,
    required this.sequence,
  });

  @override
  List<Object?> get props => [orderId, from, to, sequence];
}

class ActiveOrderState extends Equatable {
  /// The customer's most recent in-progress order, if any.
  final OrderModel? order;

  /// Current status of [order]; may be newer than `order.status`.
  final OrderStatus? status;

  /// Whether updates arrive in real time (otherwise they are polled).
  final bool isLive;

  final ActiveOrderChange? lastChange;

  const ActiveOrderState({
    this.order,
    this.status,
    this.isLive = false,
    this.lastChange,
  });

  /// True while the order should be surfaced (shortcut balloon).
  bool get hasActiveOrder => order != null && (status?.isActive ?? false);

  ActiveOrderState copyWith({
    OrderModel? order,
    OrderStatus? status,
    bool? isLive,
    ActiveOrderChange? lastChange,
  }) {
    return ActiveOrderState(
      order: order ?? this.order,
      status: status ?? this.status,
      isLive: isLive ?? this.isLive,
      lastChange: lastChange ?? this.lastChange,
    );
  }

  @override
  List<Object?> get props => [
    order?.id,
    order?.updatedAt,
    status,
    isLive,
    lastChange,
  ];
}

/// App-wide watcher for the customer's in-progress order.
///
/// Status changes arrive over the order WebSocket (`/ws/orders/{id}/status`);
/// while it is not connected the order is polled. Each transition is exposed
/// as [ActiveOrderState.lastChange] so the app can notify the customer from
/// any screen, and [ActiveOrderState.hasActiveOrder] drives the shortcut back
/// to the tracking page.
class ActiveOrderCubit extends Cubit<ActiveOrderState> {
  final OrderUsecase orderUsecase;
  final OrderStatusSourceFactory sourceFactory;
  final Duration pollInterval;

  /// Orders older than this are never surfaced as "active" (abandoned or
  /// never closed by the bar).
  final Duration maxActiveAge;
  final DateTime Function() _now;

  OrderStatusSource? _source;
  StreamSubscription<OrderStatusUpdate>? _updatesSub;
  StreamSubscription<WebSocketState>? _connectionSub;
  Timer? _pollTimer;
  int _sequence = 0;
  int _generation = 0;

  ActiveOrderCubit({
    required this.orderUsecase,
    required this.sourceFactory,
    this.pollInterval = const Duration(seconds: 20),
    this.maxActiveAge = const Duration(hours: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const ActiveOrderState());

  /// Whether [order] is still in progress and recent enough to surface.
  /// Pending orders count only once paid: unpaid ones are abandoned checkouts.
  bool isActiveOrder(OrderModel order) {
    final status = OrderStatus.fromString(order.status);
    if (!status.isActive) return false;
    if (status == OrderStatus.pending && order.paymentStatus != 'paid') {
      return false;
    }
    return _now().difference(order.createdAt) <= maxActiveAge;
  }

  /// Finds the customer's most recent active order and watches it.
  Future<void> refresh() async {
    final generation = _generation;
    final result = await orderUsecase.getMyOrders(limit: 10);
    if (isClosed || generation != _generation) return;
    result.fold((_) {}, (page) {
      OrderModel? active;
      for (final order in page.orders) {
        if (isActiveOrder(order)) {
          active = order;
          break;
        }
      }
      if (active != null) {
        trackOrder(active);
      } else if (state.order != null && !(state.status?.isActive ?? false)) {
        _stopWatching();
        emit(const ActiveOrderState());
      }
    });
  }

  /// Watches [order] (e.g. the one the customer just placed or opened).
  /// Finished orders are only recorded, not watched.
  void trackOrder(OrderModel order) {
    if (isClosed) return;
    final status = OrderStatus.fromString(order.status);
    if (state.order?.id == order.id) {
      emit(state.copyWith(order: order));
      _applyStatus(order.id, status);
      return;
    }
    _stopWatching();
    emit(ActiveOrderState(order: order, status: status));
    if (status.isActive) _watch(order.id);
  }

  /// Forgets the active order (e.g. on logout).
  Future<void> reset() async {
    _stopWatching();
    if (!isClosed) emit(const ActiveOrderState());
  }

  void _watch(int orderId) {
    final generation = _generation;
    _pollTimer = Timer.periodic(pollInterval, (_) {
      if (!(_source?.isConnected ?? false)) _poll(orderId);
    });
    sourceFactory(orderId).then((source) async {
      if (source == null) return;
      if (isClosed || generation != _generation) {
        await source.stopTracking();
        return;
      }
      _source = source;
      _updatesSub = source.statusUpdates.listen(
        (update) => _applyStatus(orderId, update.status),
      );
      _connectionSub = source.connectionState.listen((connection) {
        if (isClosed || generation != _generation) return;
        final live = connection == WebSocketState.connected;
        if (live != state.isLive) emit(state.copyWith(isLive: live));
        // Catch up on anything missed while disconnected.
        if (live) _poll(orderId);
      });
      await source.startTracking();
    });
  }

  Future<void> _poll(int orderId) async {
    final generation = _generation;
    final result = await orderUsecase.getOrder(orderId);
    if (isClosed || generation != _generation) return;
    result.fold((_) {}, (order) {
      if (state.order?.id != orderId) return;
      emit(state.copyWith(order: order));
      _applyStatus(orderId, OrderStatus.fromString(order.status));
    });
  }

  void _applyStatus(int orderId, OrderStatus status) {
    if (isClosed || state.order?.id != orderId) return;
    final previous = state.status;
    if (previous == status) return;
    // Ignore stale reads (e.g. a slow poll after a newer WebSocket update).
    if (previous != null &&
        (previous.isTerminal || status.rank < previous.rank)) {
      return;
    }
    emit(
      state.copyWith(
        status: status,
        lastChange: previous == null
            ? null
            : ActiveOrderChange(
                orderId: orderId,
                from: previous,
                to: status,
                sequence: ++_sequence,
              ),
      ),
    );
    if (status.isTerminal) {
      _stopWatching();
      if (state.isLive) emit(state.copyWith(isLive: false));
    }
  }

  /// Stops the feed and invalidates in-flight requests and source setup.
  void _stopWatching() {
    _generation++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _updatesSub?.cancel();
    _updatesSub = null;
    _connectionSub?.cancel();
    _connectionSub = null;
    final source = _source;
    _source = null;
    if (source != null) unawaited(source.stopTracking());
  }

  @override
  Future<void> close() {
    _stopWatching();
    return super.close();
  }
}
